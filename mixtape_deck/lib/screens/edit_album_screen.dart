import 'dart:io';

import 'package:flutter/material.dart';
import '../widgets/cover_picker.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../lyrics_downloader.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/cover_image.dart';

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
  bool _switching = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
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

  bool get _changed =>
      _title.text != _album.title ||
      _artist.text != _album.artist ||
      _album.tracks.any((t) => _tracks[t.id]?.text != t.title);

  Future<void> _write() => context.read<LibraryStore>().updateAlbum(
        _album,
        title: _title.text,
        artist: _artist.text,
        trackTitles: {for (final e in _tracks.entries) e.key: e.value.text},
      );

  /// Same gesture as the tape screen: left = next tape, right = previous.
  /// Unsaved edits are saved before moving on, so nothing is lost.
  Future<void> _onSwipeEnd(DragEndDetails d) async {
    final v = d.primaryVelocity ?? 0;
    final int step;
    if (v < -300 || (v <= 0 && _dx < -60)) {
      step = 1;
    } else if (v > 300 || (v >= 0 && _dx > 60)) {
      step = -1;
    } else {
      return;
    }
    if (_switching) return;
    // Pick the neighbor before saving: a new title can re-sort the list.
    final albums = context.read<LibraryStore>().albums;
    final i = albums.indexWhere((a) => a.id == _album.id);
    final next = i + step;
    if (i < 0 || next < 0 || next >= albums.length) return;
    _switching = true;
    if (_changed) await _write();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    final old = _controllers;
    setState(() {
      _album = albums[next];
      _load();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in old) {
        c.dispose();
      }
      _switching = false;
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
    await _write();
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
        key: ValueKey<String>(_album.id),
        padding: const EdgeInsets.all(20),
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) => _dx = 0,
            onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
            onHorizontalDragEnd: _onSwipeEnd,
            child: Center(
              child: SizedBox(
                width: 200,
                height: 200,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: CoverImage(path: _album.coverPath, cacheWidth: 600),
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
