/// Export / import buttons for playlists (.m3u, .m3u8, or a .zip backup).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'library_store.dart';
import 'm3u.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets/export_overlay.dart';
import 'widgets/playlist_cover.dart';

String _safeName(String s) {
  final c = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
  if (c.isEmpty) return 'playlist';
  return c.length > 60 ? c.substring(0, 60).trim() : c;
}

Future<void> _save(ScaffoldMessengerState messenger, String fileName,
    List<int> bytes, String done) async {
  try {
    final saved = await FilePicker.platform.saveFile(
      dialogTitle: 'Save',
      fileName: fileName,
      type: FileType.any,
      bytes: Uint8List.fromList(bytes),
    );
    if (saved != null) messenger.showSnackBar(SnackBar(content: Text(done)));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
  }
}

/// One playlist: the user picks M3U8 or M3U.
Future<void> exportPlaylist(BuildContext context, Playlist x) async {
  final store = context.read<LibraryStore>();
  final messenger = ScaffoldMessenger.of(context);
  final ext = await showModalBottomSheet<String>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in const ['m3u8', 'm3u'])
            ListTile(
              leading: Icon(Icons.upload_rounded, color: kOrange),
              title: Text('Export as .$e'),
              onTap: () => Navigator.pop(sheet, e),
            ),
        ],
      ),
    ),
  );
  if (ext == null) return;
  await _save(messenger, '${_safeName(x.name)}.$ext',
      utf8.encode(store.playlistM3u(x)), 'Playlist exported');
}

/// Export: the user picks WHICH playlists, then one playlist becomes a single
/// .m3u8 file and several become one .zip (each as its own .m3u8).
Future<void> backupPlaylists(BuildContext context) async {
  final store = context.read<LibraryStore>();
  final messenger = ScaffoldMessenger.of(context);
  final all = store.savedPlaylists;
  if (all.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('No playlists to export yet.')));
    return;
  }
  final chosen = await showModalBottomSheet<List<Playlist>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF111111),
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _PlaylistPicker(playlists: all),
  );
  if (chosen == null || chosen.isEmpty) return;

  final stamp = DateTime.now().toIso8601String().substring(0, 10);
  if (chosen.length == 1) {
    final x = chosen.first;
    await _save(messenger, '${_safeName(x.name)}.m3u8',
        utf8.encode(store.playlistM3u(x)), 'Playlist exported');
    return;
  }
  final archive = Archive();
  final used = <String>{};
  for (final x in chosen) {
    final base = _safeName(x.name);
    var name = base;
    for (var n = 2; !used.add(name.toLowerCase()); n++) {
      name = '$base ($n)';
    }
    final bytes = utf8.encode(store.playlistM3u(x));
    archive.addFile(ArchiveFile('$name.m3u8', bytes.length, bytes));
  }
  await _save(messenger, 'resonance_playlists_$stamp.zip',
      ZipEncoder().encode(archive)!, '${chosen.length} playlists exported');
}

class _PlaylistPicker extends StatefulWidget {
  const _PlaylistPicker({required this.playlists});
  final List<Playlist> playlists;

  @override
  State<_PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<_PlaylistPicker> {
  late final Set<String> _sel = {for (final p in widget.playlists) p.id};

  bool get _all => _sel.length == widget.playlists.length;

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.78;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 34,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 12, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Export playlists',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      if (_all) {
                        _sel.clear();
                      } else {
                        _sel.addAll(widget.playlists.map((p) => p.id));
                      }
                    }),
                    child: Text(_all ? 'Select none' : 'Select all',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600, color: kOrange)),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                children: [
                  for (final p in widget.playlists)
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setState(() {
                        _sel.contains(p.id) ? _sel.remove(p.id) : _sel.add(p.id);
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 42,
                                height: 42,
                                child: PlaylistCover(playlist: p, cacheWidth: 120),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 15, fontWeight: FontWeight.w600)),
                                  Text(
                                      '${p.trackIds.length} ${p.trackIds.length == 1 ? 'song' : 'songs'}',
                                      style: const TextStyle(fontSize: 12, color: kMuted)),
                                ],
                              ),
                            ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _sel.contains(p.id) ? kOrange : Colors.transparent,
                                border: Border.all(
                                    color: _sel.contains(p.id) ? kOrange : Colors.white38,
                                    width: 1.6),
                              ),
                              child: _sel.contains(p.id)
                                  ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 14),
              child: SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: kOrange,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.white12,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: _sel.isEmpty
                      ? null
                      : () => Navigator.pop(context,
                          [for (final p in widget.playlists) if (_sel.contains(p.id)) p]),
                  child: Text(
                      _sel.isEmpty ? 'Export' : 'Export ${_sel.length}',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pick .m3u / .m3u8 files or a backup .zip.
Future<void> importPlaylists(BuildContext context) async {
  final store = context.read<LibraryStore>();
  final messenger = ScaffoldMessenger.of(context);
  final picked = <String>[];
  try {
    final res = await FilePicker.platform
        .pickFiles(type: FileType.any, allowMultiple: true);
    if (res == null) return;

    var lists = 0, found = 0, missing = 0, skipped = 0;
    Future<void> one(String fileName, List<int> bytes) async {
      final m = parseM3u(decodeM3u(bytes));
      final fallback = fileName.split('/').last.replaceFirst(
          RegExp(r'\.m3u8?$', caseSensitive: false), '');
      final r = await store.importM3u(m, fallback);
      if (r.imported) lists++;
      found += r.found;
      missing += r.missing;
    }

    for (final f in res.files) {
      final path = f.path;
      if (path == null) continue;
      picked.add(path);
      final lower = f.name.toLowerCase();
      try {
        if (lower.endsWith('.m3u') || lower.endsWith('.m3u8')) {
          await one(f.name, await File(path).readAsBytes());
        } else if (lower.endsWith('.zip')) {
          final zip = ZipDecoder().decodeBytes(await File(path).readAsBytes());
          for (final z in zip.files) {
            final n = z.name.toLowerCase();
            if (z.isFile && (n.endsWith('.m3u') || n.endsWith('.m3u8'))) {
              await one(z.name, z.content as List<int>);
            }
          }
        } else {
          skipped++;
        }
      } catch (_) {
        skipped++;
      }
    }

    final text = [
      'Imported $lists ${lists == 1 ? 'playlist' : 'playlists'}: $found songs found',
      if (missing > 0) '$missing not in your library',
      if (skipped > 0) '$skipped ${skipped == 1 ? 'file' : 'files'} could not be read',
    ].join(', ');
    messenger.showSnackBar(SnackBar(content: Text('$text.')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Could not import: $e')));
  } finally {
    // only our own picker copies: a tape import may be using the cache too
    for (final path in picked) {
      try {
        if (path.contains('/cache/')) await File(path).delete();
      } catch (_) {}
    }
  }
}

/// Zips the audio files in the background and reports progress (0..1).
Future<List<int>> _zipFiles(List<(String, String)> files, SendPort port) =>
    Isolate.run(() {
      final archive = Archive();
      for (var i = 0; i < files.length; i++) {
        final (name, path) = files[i];
        final bytes = File(path).readAsBytesSync();
        // Music is already compressed, so just store it.
        archive.addFile(ArchiveFile(name, bytes.length, bytes)..compress = false);
        port.send(0.8 * (i + 1) / files.length);
      }
      return ZipEncoder().encode(archive)!;
    });

/// Saves songs as "[zipName].zip". [coverPath] is added to the zip (whole
/// tapes); [art] is only what the animation shows.
Future<void> exportSongs(BuildContext context, List<TrackRef> refs,
    String zipName, {String? coverPath, String? art}) async {
  if (refs.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final files = <(String, String)>[];
  for (var i = 0; i < refs.length; i++) {
    final t = refs[i].track;
    final number = '${i + 1}'.padLeft(2, '0');
    files.add(('$number - ${_safeName(t.title)}${p.extension(t.path)}', t.path));
  }
  if (coverPath != null && File(coverPath).existsSync()) {
    files.add(('cover${p.extension(coverPath)}', coverPath));
  }

  final progress = ValueNotifier<double>(0);
  final port = ReceivePort();
  port.listen((v) => progress.value = v as double);
  final route = PageRouteBuilder<void>(
    opaque: false,
    pageBuilder: (_, __, ___) => ExportOverlay(
      progress: progress,
      name: zipName,
      cover: coverPath ?? art ?? refs.first.album.coverPath,
      songCovers: [for (final r in refs.take(8)) r.album.coverPath],
      count: refs.length,
    ),
    transitionsBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
  );
  navigator.push(route);
  try {
    // Both must finish: a small export still gets the whole animation.
    final results = await Future.wait<Object?>([
      _zipFiles(files, port.sendPort),
      Future<void>.delayed(kSwallowTime),
    ]);
    progress.value = 1;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await _save(messenger, '${_safeName(zipName)}.zip',
        results.first as List<int>, 'Exported');
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Could not export: $e')));
  } finally {
    port.close();
    navigator.removeRoute(route);
  }
}
