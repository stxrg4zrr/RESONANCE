import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../art_color.dart';
import '../library_store.dart';
import '../lyrics.dart';
import '../player_controller.dart';
import '../theme.dart';
import '../widgets/cover_image.dart';
import '../widgets/dithered_fill.dart';
import '../widgets/live_position.dart';
import '../widgets/play_pause_button.dart';
import '../widgets/seek_bar.dart';
import 'lrclib_screen.dart';

void openLyrics(BuildContext context) {
  Navigator.of(context).push(PageRouteBuilder<void>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 250),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, __, ___) => const LyricsScreen(),
    transitionsBuilder: (_, anim, __, child) =>
        FadeTransition(opacity: anim, child: child),
  ));
}

/// The round bubble in the player (where "stop" used to be). Shows the line
/// that is being sung (synced lyrics) or "Lyrics"; tap = open the lyrics.
/// Its colors follow the cover of the tape.
class LyricsBubble extends StatelessWidget {
  const LyricsBubble({super.key});

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    final store = context.watch<LibraryStore>();
    final r = pl.current;
    if (r == null) return const SizedBox(height: 48);
    final text = store.lyricsOf(r.track.id);
    final parsed = text == null ? null : parseLyricsCached(r.track.id, text);

    return TapeColorBuilder(
      path: r.album.coverPath,
      builder: (context, c) {
        final bg = ArtColor.deep(c, l: 0.26);
        final fg = ArtColor.light(c);
        Widget label(String s) => Text(
              s,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontFamily: kPoppins,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: fg),
            );
        Widget child;
        if (parsed != null && parsed.synced) {
          child = LiveLyricLine(
            parsed: parsed,
            leadMs: 0,
            builder: (_, i) => _RollingLine(
              id: '${r.track.id}_$i',
              text: i < 0 ? 'Lyrics' : parsed.lines[i].text,
              builder: label,
            ),
          );
        } else {
          child = _RollingLine(id: 'lyrics_idle', text: 'Lyrics', builder: label);
        }
        return GestureDetector(
          onTap: () => openLyrics(context),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            height: 48,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(24),
            ),
            child: child,
          ),
        );
      },
    );
  }
}

/// Lark-style line change inside the bubble. The old line and the next line sit
/// on one vertical strip (the next one exactly one bubble-height below). The
/// strip rolls up by one bubble-height: the old line leaves through the top
/// edge while the new one comes up from the bottom edge. No fade, no overlap,
/// clipped by the bubble. Timing/curve measured frame by frame from the Lark
/// Player screen recording (about 0.6 s, slow start, speeding up, stops at the
/// end).
class _RollingLine extends StatefulWidget {
  const _RollingLine({
    required this.id,
    required this.text,
    required this.builder,
  });

  /// Changes whenever a different line becomes active (even if the text is
  /// the same as the line before).
  final String id;
  final String text;
  final Widget Function(String) builder;

  @override
  State<_RollingLine> createState() => _RollingLineState();
}

class _RollingLineState extends State<_RollingLine>
    with SingleTickerProviderStateMixin {
  static const double _h = 48; // the bubble's height
  static const Curve _curve = Cubic(0.5, 0.1, 1.0, 1.0);

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
    value: 1.0, // resting: nothing is rolling
  );
  late String _id = widget.id;
  late String _newText = widget.text;
  String _oldText = '';

  @override
  void didUpdateWidget(covariant _RollingLine old) {
    super.didUpdateWidget(old);
    if (widget.id != _id) {
      // whatever was showing last becomes the line that leaves
      _oldText = _newText;
      _id = widget.id;
      _newText = widget.text;
      _c.forward(from: 0);
    } else if (widget.text != _newText) {
      _newText = widget.text; // same line, text edited: just swap it
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _h,
      width: double.infinity,
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) {
            final p = _curve.transform(_c.value);
            Widget slot(double top, String t) => Positioned(
                  left: 0,
                  right: 0,
                  top: top,
                  height: _h,
                  child: Center(child: widget.builder(t)),
                );
            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (p < 1) slot(-p * _h, _oldText),
                slot((1 - p) * _h, _newText),
              ],
            );
          },
        ),
      ),
    );
  }
}

class LyricsScreen extends StatefulWidget {
  const LyricsScreen({super.key});

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen>
    with SingleTickerProviderStateMixin {
  final ScrollController _sc = ScrollController();
  final ValueNotifier<int> _active = ValueNotifier<int>(-1);
  late final LiveClock _clock;
  late final PlayerController _pl;
  List<GlobalKey> _keys = [];
  ParsedLyrics? _parsed;
  String? _parsedKey;
  bool _userDrag = false;
  Timer? _dragTimer;

  @override
  void initState() {
    super.initState();
    _pl = context.read<PlayerController>();
    // Checks the song position on every frame while playing (60 fps), so a
    // line becomes active exactly on time, not up to 250 ms late.
    _clock = LiveClock(vsync: this, pl: _pl, onTick: _tick, onReport: _tick);
  }

  @override
  void dispose() {
    _clock.dispose();
    _dragTimer?.cancel();
    _sc.dispose();
    _active.dispose();
    super.dispose();
  }

  void _tick() {
    final p = _parsed;
    if (!mounted || p == null || !p.synced) return;
    final i = p.activeIndex(_pl.livePosition.inMilliseconds + 80);
    if (i != _active.value) {
      _active.value = i;
      _scrollTo(i);
    }
  }

  void _scrollTo(int i) {
    if (_userDrag || i < 0 || i >= _keys.length) return;
    final ctx = _keys[i].currentContext;
    if (ctx == null || !mounted) return;
    Scrollable.ensureVisible(ctx,
        alignment: 0.26,
        // the sung line moves up while it blurs
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeOutCubic);
  }

  void _ensureParsed(String trackId, String? text) {
    final key = '$trackId|${text?.hashCode}|${text?.length}';
    if (key == _parsedKey) return;
    _parsedKey = key;
    _parsed = text == null ? null : parseLyricsCached(trackId, text);
    _keys = List.generate(_parsed?.lines.length ?? 0, (_) => GlobalKey());
    // not inside build: it would notify listeners while building
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _active.value = -1;
      if (_sc.hasClients) _sc.jumpTo(0);
      _tick(); // pick the right line at once (also when paused)
    });
  }

  Future<void> _upload(String trackId) async {
    final store = context.read<LibraryStore>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final res = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = res?.files.single.path;
    if (path == null) return;
    final f = File(path);
    if (await f.length() > 2 * 1024 * 1024) {
      messenger?.showSnackBar(const SnackBar(content: Text('That file is too big for lyrics.')));
      return;
    }
    var s = utf8.decode(await f.readAsBytes(), allowMalformed: true);
    if (s.startsWith('\uFEFF')) s = s.substring(1);
    await store.setLyrics(trackId, s);
    messenger?.showSnackBar(const SnackBar(content: Text('Lyrics uploaded')));
  }

  Future<void> _modify(String trackId, String current, Color c) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LyricsEditorScreen(trackId: trackId, initial: current, color: c),
    ));
  }

  /// Opens lrclib.net with "[song] [artist]" searched; lyrics copied there
  /// are pasted into this song automatically.
  Future<void> _search(String trackId, String title, String artist, Color c) async {
    if (Platform.isWindows) {
      // No in-app browser on Windows: open the default one.
      Process.run('rundll32', [
        'url.dll,FileProtocolHandler',
        'https://lrclib.net/search/${Uri.encodeComponent('$title $artist')}',
      ]);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Copy the lyrics in your browser, then paste them here.')));
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LrclibScreen(
          trackId: trackId, title: title, artist: artist, color: c),
    ));
  }

  Widget _pill(Color c, IconData icon, String text, VoidCallback onTap) {
    final fg = ArtColor.light(c);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          color: fg.withAlpha(0x26),
          borderRadius: BorderRadius.circular(22),
        ),
        // three pills share one row; the text shrinks a little on narrow phones
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 5),
              Text(text,
                  maxLines: 1,
                  style: TextStyle(
                      fontFamily: kPoppins,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: fg)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    final store = context.watch<LibraryStore>();
    final r = pl.current;
    if (r == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return const Material(color: Colors.black);
    }
    final text = store.lyricsOf(r.track.id);
    _ensureParsed(r.track.id, text);
    final parsed = _parsed;

    return TapeColorBuilder(
      path: r.album.coverPath,
      builder: (context, c) {
        final light = ArtColor.light(c);
        return Material(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // smooth, band-free diagonal gradient (no visible lines)
              Positioned.fill(
                child: DitheredFill.diagonal(
                  color: ArtColor.deep(c, l: 0.30),
                  to: ArtColor.deep(c, l: 0.11),
                ),
              ),
              SafeArea(
              child: Column(
                children: [
                  // header: close, small cover, title / artist
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 16, 0),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 34),
                          color: Colors.white,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 46,
                            height: 46,
                            child: CoverImage(path: r.album.coverPath, cacheWidth: 160),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontFamily: kPoppins,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white)),
                              Text(r.album.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontFamily: kPoppins, fontSize: 14, color: light)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: _pill(c, Icons.upload_file_rounded, 'Upload lyrics',
                              () => _upload(r.track.id)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _pill(c, Icons.search_rounded, 'Search lyrics',
                              () => _search(r.track.id, r.track.title, r.album.artist, c)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _pill(c, Icons.edit_rounded, 'Modify lyrics',
                              () => _modify(r.track.id, text ?? '', c)),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (b) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
                        stops: [0, 0.05, 0.92, 1],
                      ).createShader(b),
                      child: _body(parsed, pl, c, light),
                    ),
                  ),
                  // progress + controls
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
                    child: StreamBuilder<Duration?>(
                      stream: pl.durationStream,
                      initialData: pl.duration,
                      builder: (_, ds) => LivePosition(
                        builder: (_, pos) => ValueListenableBuilder<Duration?>(
                          valueListenable: pl.scrub,
                          builder: (_, sc, __) => SeekBar(
                            position: sc ?? pos,
                            duration: ds.data ?? Duration.zero,
                            onSeek: pl.seek,
                            color: light,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          iconSize: 42,
                          color: Colors.white,
                          onPressed: pl.previous,
                          icon: const Icon(Icons.skip_previous_rounded),
                        ),
                        const SizedBox(width: 18),
                        PlayPauseButton(
                          playing: pl.playing,
                          onTap: pl.toggle,
                          size: 40,
                          diameter: 68,
                          color: ArtColor.deep(c, l: 0.14),
                          background: Colors.white,
                        ),
                        const SizedBox(width: 18),
                        IconButton(
                          iconSize: 42,
                          color: Colors.white,
                          onPressed: pl.next,
                          icon: const Icon(Icons.skip_next_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ],
          ),
        );
      },
    );
  }

  Widget _body(ParsedLyrics? parsed, PlayerController pl, Color c, Color light) {
    if (parsed == null || parsed.lines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Text(
            'No lyrics yet.\n\nTap "Upload lyrics" to pick a .lrc or .txt file, "Search lyrics" to find them on lrclib.net, or "Modify lyrics" to type or paste them.\n\n'
            'Put a time like [00:43.73] before a line to make the lyrics synced.',
            textAlign: TextAlign.center,
            style: TextStyle(fontFamily: kPoppins, fontSize: 15, height: 1.5, color: light),
          ),
        ),
      );
    }

    if (!parsed.synced) {
      // normal lyrics: big bold text that just scrolls
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 80),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final l in parsed.lines)
              l.text.isEmpty
                  ? const SizedBox(height: 22)
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Text(l.text,
                          style: TextStyle(
                              fontFamily: kPoppins,
                              fontSize: 27,
                              height: 1.22,
                              fontWeight: FontWeight.w700,
                              color: light)),
                    ),
          ],
        ),
      );
    }

    // synced lyrics: active line sharp and white, the others dim and blurred;
    // tap a line to jump to that moment of the song.
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is ScrollStartNotification && n.dragDetails != null) {
          _userDrag = true;
          _dragTimer?.cancel();
        } else if (n is ScrollEndNotification && _userDrag) {
          _dragTimer?.cancel();
          _dragTimer = Timer(const Duration(seconds: 2), () => _userDrag = false);
        }
        return false;
      },
      child: SingleChildScrollView(
        controller: _sc,
        padding: const EdgeInsets.fromLTRB(24, 70, 24, 280),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < parsed.lines.length; i++)
              GestureDetector(
                key: _keys[i],
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _userDrag = false;
                  pl.seek(Duration(milliseconds: parsed.lines[i].ms ?? 0));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: _SyncedLine(
                    text: parsed.lines[i].text,
                    index: i,
                    active: _active,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One lyric line. It listens to the "active line" itself, so when the song
/// moves on only TWO lines animate (the one that was sung and the new one);
/// every other line is not rebuilt and is drawn from its cached layer.
/// One controller drives size, brightness and blur together, in one frame.
class _SyncedLine extends StatefulWidget {
  const _SyncedLine({required this.text, required this.index, required this.active});

  final String text;
  final int index;
  final ValueListenable<int> active;

  @override
  State<_SyncedLine> createState() => _SyncedLineState();
}

class _SyncedLineState extends State<_SyncedLine>
    with SingleTickerProviderStateMixin {
  static const double _blur = 3.6;
  static final ui.ImageFilter _blurFilter =
      ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur, tileMode: TileMode.decal);
  static const TextStyle _style = TextStyle(
    fontFamily: kPoppins,
    fontSize: 27,
    height: 1.22,
    fontWeight: FontWeight.w700,
    color: Colors.white,
  );

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320), // new line sharpens
    reverseDuration: const Duration(milliseconds: 140), // old line blurs away fast
    value: _isActive ? 1.0 : 0.0,
  );
  Timer? _delay;

  bool get _isActive => widget.active.value == widget.index;

  @override
  void initState() {
    super.initState();
    widget.active.addListener(_onActive);
  }

  @override
  void didUpdateWidget(covariant _SyncedLine old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) {
      old.active.removeListener(_onActive);
      widget.active.addListener(_onActive);
    }
  }

  void _onActive() {
    _delay?.cancel();
    if (_isActive) {
      // The line that was sung blurs and moves up first; the new line comes
      // in a moment later, so the two are never sharp at the same time.
      _delay = Timer(const Duration(milliseconds: 110), () {
        if (mounted && _isActive) _c.forward();
      });
    } else if (_c.value > 0) {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    widget.active.removeListener(_onActive);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = Curves.easeOutCubic.transform(_c.value);
          // Brightness through the text color (no extra opacity layer); only
          // the color changes, so the text is not laid out again.
          final scaled = Transform.scale(
            scale: 0.94 + 0.06 * t,
            alignment: Alignment.centerLeft,
            child: Text(
              widget.text,
              style: _style.copyWith(
                  color: Colors.white.withAlpha((0x66 + (0xFF - 0x66) * t).round())),
            ),
          );
          if (t >= 0.999) return scaled; // sharp: no blur layer at all
          if (_c.isAnimating) {
            final s = (_blur * (1 - t)).clamp(0.05, _blur).toDouble();
            return ImageFiltered(
              imageFilter:
                  ui.ImageFilter.blur(sigmaX: s, sigmaY: s, tileMode: TileMode.decal),
              child: scaled,
            );
          }
          return ImageFiltered(imageFilter: _blurFilter, child: scaled);
        },
      ),
    );
  }
}

/// Type or paste lyrics. Put [mm:ss.xx] before a line to sync it.
class LyricsEditorScreen extends StatefulWidget {
  const LyricsEditorScreen(
      {super.key, required this.trackId, required this.initial, required this.color});

  final String trackId;
  final String initial;
  final Color color;

  @override
  State<LyricsEditorScreen> createState() => _LyricsEditorScreenState();
}

class _LyricsEditorScreenState extends State<LyricsEditorScreen> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = ArtColor.light(widget.color);
    TextStyle btn() => TextStyle(
        fontFamily: kPoppins, fontSize: 17, fontWeight: FontWeight.w600, color: light);
    return Scaffold(
      backgroundColor: ArtColor.deep(widget.color, l: 0.12),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Cancel', style: btn()),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Clear',
                    icon: Icon(Icons.delete_outline_rounded, color: light),
                    onPressed: () => setState(_ctl.clear),
                  ),
                  TextButton(
                    onPressed: () async {
                      final nav = Navigator.of(context);
                      await context.read<LibraryStore>().setLyrics(widget.trackId, _ctl.text);
                      nav.pop();
                    },
                    child: Text('Save', style: btn()),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: TextField(
                  controller: _ctl,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  cursorColor: light,
                  style: const TextStyle(
                      fontFamily: kPoppins, fontSize: 16, height: 1.5, color: Colors.white),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText:
                        'Type or paste the lyrics here.\n\nFor synced lyrics put the time before each line, like:\n[00:43.73] It\'s not gonna work for you',
                    hintStyle: TextStyle(
                        fontFamily: kPoppins, fontSize: 15, height: 1.5, color: light.withAlpha(0x88)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
