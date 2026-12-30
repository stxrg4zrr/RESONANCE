import 'dart:io';

import 'package:flutter/material.dart';
import '../widgets/cover_picker.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../lyrics_downloader.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/cover_image.dart';
import '../widgets/fade_route.dart';

/// Rename the album/artist/tracks and pick a custom cover from the gallery.
/// Changes are saved inside the app's library (original files are not touched).
class EditAlbumScreen extends StatefulWidget {
  const EditAlbumScreen({super.key, required this.album});

  final Album album;

  @override
  State<EditAlbumScreen> createState() => _EditAlbumScreenState();
}

class _EditAlbumScreenState extends State<EditAlbumScreen> {
  late Album _album = widget.album;
  late TextEditingController _title;
  late TextEditingController _artist;
  late Map<String, TextEditingController> _tracks;
  double _dx = 0;

  @override
  void initState() {
    super.initState();
    _loadFields();
  }

  void _loadFields() {
    _title = TextEditingController(text: _album.title);
    _artist = TextEditingController(text: _album.artist);
    _tracks = {
      for (final t in _album.tracks) t.id: TextEditingController(text: t.title),
    };
  }

  List<TextEditingController> get _controllers =>
      [_title, _artist, ..._tracks.values];

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  /// True when a field was really edited (empty fields are never saved).
  bool get _edited {
    bool differs(TextEditingController? c, String old) {
      final v = c?.text.trim() ?? '';
      return v.isNotEmpty && v != old.trim();
    }

    return differs(_title, _album.title) ||
        differs(_artist, _album.artist) ||
        _album.tracks.any((t) => differs(_tracks[t.id], t.title));
  }

  Future<void> _store() => context.read<LibraryStore>().updateAlbum(
        _album,
        title: _title.text,
        artist: _artist.text,
        trackTitles: {for (final e in _tracks.entries) e.key: e.value.text},
      );

  /// Swipe on the cover, same as the tape page: left = next tape, right =
  /// previous one. Stops at the first and last tape. Edits are saved first.
  void _onSwipeEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final int step;
    if (v < -300 || (v <= 0 && _dx < -60)) {
      step = 1;
    } else if (v > 300 || (v >= 0 && _dx > 60)) {
      step = -1;
    } else {
      return;
    }
    final albums = context.read<LibraryStore>().albums;
    final i = albums.indexWhere((a) => a.id == _album.id);
    final next = i + step;
    if (i < 0 || next < 0 || next >= albums.length) return;
    // Picked before saving: a rename can change the order of the list.
    final target = albums[next];
    if (_edited) {
      _store();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Changes saved')));
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final old = _controllers;
    setState(() {
      _album = target;
      _loadFields();
    });
    // Only after the fields have let go of them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in old) {
        c.dispose();
      }
    });
  }

  Future<void> _pickCover() async {
    final store = context.read<LibraryStore>();
    final path = await pickCoverImage(context);
    if (path == null) return;
    await store.setAlbumCover(_album, path);
  }

  void _downloadLyrics() {
    final messenger = ScaffoldMessenger.of(context);
    final n = context.read<LyricsDownloader>().startAlbum(_album);
    messenger.showSnackBar(SnackBar(
        content: Text(n == 0
            ? 'Every song on this tape already has lyrics.'
            : 'Looking up lyrics for $n songs...')));
  }

  Future<void> _save() async {
    await _store();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    context.watch<LibraryStore>();
    final dl = context.watch<LyricsDownloader>();
    final busy = dl.isBusy(_album);
    final (done, total) = dl.progressOf(_album);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit tape'),
        actions: [
          TextButton(
            onPressed: _save,
            child: Text('SAVE',
                style: TextStyle(color: kOrange, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: GestureDetector(
              onHorizontalDragStart: (_) => _dx = 0,
              onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
              onHorizontalDragEnd: _onSwipeEnd,
              child: SizedBox(
                width: 200,
                height: 200,
                child: AnimatedSwitcher(
                  duration: kFadeIn,
                  child: ClipRRect(
                    key: ValueKey<String>(_album.id),
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox.expand(
                      child: CoverImage(path: _album.coverPath, cacheWidth: 600),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: TextButton.icon(
              onPressed: _pickCover,
              icon: const Icon(Icons.image_outlined),
              label: const Text('Change cover from gallery'),
            ),
          ),
          Center(
            child: TextButton.icon(
              onPressed: busy ? null : _downloadLyrics,
              icon: busy
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.4, color: kOrange))
                  : const Icon(Icons.cloud_download_rounded),
              label: Text(busy
                  ? 'Downloading lyrics  ·  $done out of $total'
                  : 'Download lyrics'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'Album / mixtape title'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _artist,
            decoration: const InputDecoration(labelText: 'Artist'),
          ),
          const SizedBox(height: 24),
          Text('TRACKS',
              style: TextStyle(
                  color: kOrange,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                  fontSize: 12)),
          const SizedBox(height: 8),
          for (var i = 0; i < _album.tracks.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: TextField(
                controller: _tracks[_album.tracks[i].id],
                decoration: InputDecoration(
                  prefixText: '${i + 1}   ',
                  prefixStyle: const TextStyle(color: kMuted),
                  isDense: true,
                ),
              ),
            ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }
}
