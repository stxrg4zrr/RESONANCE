import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app_keys.dart';
import '../art_color.dart';
import '../library_store.dart';
import '../theme.dart';

/// "Search lyrics": opens lrclib.net with "[song] [artist]" already searched.
/// While this page is open the clipboard is watched: the moment the user
/// copies lyrics on the site, they are saved as the lyrics of the song and
/// the page closes by itself.
class LrclibScreen extends StatefulWidget {
  const LrclibScreen({
    super.key,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.color,
  });

  final String trackId;
  final String title;
  final String artist;
  final Color color;

  @override
  State<LrclibScreen> createState() => _LrclibScreenState();
}

class _LrclibScreenState extends State<LrclibScreen> {
  late final WebViewController _web;
  late final String _query;
  Timer? _poll;
  String? _baseline; // clipboard text when the page opened (not lyrics)
  bool _reading = false;
  bool _done = false;
  int _progress = 0;

  /// "[Song name] [artist name]" - a "(feat. ...)" part of the title is left
  /// out because it makes the lrclib search miss the song.
  static String buildQuery(String title, String artist) {
    final t = title
        .replaceAll(
            RegExp(r'[\(\[]\s*(feat|ft|featuring|prod)\b[^\)\]]*[\)\]]?',
                caseSensitive: false),
            ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final a = artist.trim();
    return [if (t.isNotEmpty) t else title.trim(), if (a.isNotEmpty) a]
        .join(' ');
  }

  @override
  void initState() {
    super.initState();
    _query = buildQuery(widget.title, widget.artist);
    final url = 'https://lrclib.net/search/${Uri.encodeComponent(_query)}';
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onPageFinished: (_) => _typeQueryIfEmpty(),
      ))
      ..loadRequest(Uri.parse(url));
    _startWatching();
  }

  /// Backup for the search: if the page's search box is empty, type the
  /// query into it like a person would.
  Future<void> _typeQueryIfEmpty() async {
    try {
      final q = jsonEncode(_query);
      await _web.runJavaScript('''
(function(q){
  var i=document.querySelector('input[type="search"],input[type="text"],input:not([type])');
  if(i && !i.value){
    var set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;
    set.call(i,q);
    i.dispatchEvent(new Event('input',{bubbles:true}));
    i.dispatchEvent(new Event('change',{bubbles:true}));
  }
})($q);
''');
    } catch (_) {}
  }

  Future<void> _startWatching() async {
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      _baseline = d?.text;
    } catch (_) {}
    _poll = Timer.periodic(const Duration(milliseconds: 700), (_) => _check());
  }

  bool _looksLikeLyrics(String s) {
    final t = s.trim();
    return t.length >= 30 && t.contains('\n');
  }

  Future<void> _check() async {
    if (_reading || _done || !mounted) return;
    _reading = true;
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      final text = d?.text;
      if (!mounted) return;
      if (text == null || text == _baseline || !_looksLikeLyrics(text)) return;
      _done = true;
      _poll?.cancel();
      var s = text.replaceAll('\r\n', '\n');
      if (s.startsWith('\uFEFF')) s = s.substring(1);
      await context.read<LibraryStore>().setLyrics(widget.trackId, s);
      messengerKey.currentState?.showSnackBar(const SnackBar(
          content: Text('Lyrics copied from lrclib and added to the song')));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      // reading the clipboard can fail for a moment; try again next tick
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _back() async {
    if (await _web.canGoBack()) {
      await _web.goBack();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final light = ArtColor.light(widget.color);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: ArtColor.deep(widget.color, l: 0.14),
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Search lyrics',
                  style: TextStyle(
                      fontFamily: kPoppins, fontSize: 16, fontWeight: FontWeight.w700)),
              Text(_query,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: kPoppins, fontSize: 12, color: light)),
            ],
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _progress < 100
                ? LinearProgressIndicator(
                    value: _progress / 100,
                    minHeight: 2,
                    color: light,
                    backgroundColor: Colors.transparent)
                : const SizedBox(height: 2),
          ),
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              color: ArtColor.deep(widget.color, l: 0.20),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                'Open a result and copy its lyrics. They are added to the song automatically.',
                style: TextStyle(fontFamily: kPoppins, fontSize: 12.5, color: light),
              ),
            ),
            Expanded(child: WebViewWidget(controller: _web)),
          ],
        ),
      ),
    );
  }
}
