/// "Export" (selection mode and tape page): packs songs into one .zip, each
/// song named from its own tags. Playlists are laid out as
/// Artist / Album / Song; a tape is just the songs.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show Rect;

import 'package:archive/archive_io.dart';
import 'package:audio_metadata_reader/audio_metadata_reader.dart'
    show readMetadata;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'text_fix.dart';
import 'widgets/export_magic.dart';

bool _exporting = false;

/// What the isolate needs about one song (the last three are fallbacks).
typedef _Song = ({String path, String title, String artist, String album});

/// A name that is safe as a folder or file name on phones and PCs.
String _clean(String? value, String fallback) {
  var t = fixTagText(value ?? '')
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
      .trim();
  if (t.length > 80) t = t.substring(0, 80);
  t = t.replaceAll(RegExp(r'[. ]+$'), ''); // Windows rejects these
  if (t.isNotEmpty) return t;
  return fallback.isEmpty ? 'Unknown' : _clean(fallback, '');
}

/// "Utopia - Travis Scott.zip" or "[playlist name].zip". Unlike [_clean] it
/// keeps a final dot ("DAMN."), which is fine in front of ".zip".
String _zipName(String name) {
  var t = fixTagText(name)
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
      .trim();
  // File names have a byte limit, and Arabic etc. take several per letter.
  final runes = t.runes.toList();
  if (runes.length > 80) t = String.fromCharCodes(runes.take(80)).trim();
  return '${t.isEmpty ? 'Songs' : t}.zip';
}

/// Runs in a background isolate so the screen stays smooth.
Future<int> _writeZip(String zipPath, List<_Song> songs, bool flat,
    SendPort progress) async {
  var seen = 0;
  final enc = ZipFileEncoder()..create(zipPath);
  final used = <String>{};
  // "Playboi Carti" and "playboi carti" go into the same folder.
  final folders = <String, String>{};
  String folder(String path) =>
      folders.putIfAbsent(path.toLowerCase(), () => path);
  var added = 0;
  for (final song in songs) {
    progress.send(seen++); // songs finished so far
    final file = File(song.path);
    if (!file.existsSync()) continue;
    String? title, artist, album;
    try {
      final md = readMetadata(file, getImage: false);
      title = md.title;
      artist = md.artist;
      album = md.album;
    } catch (_) {} // no readable tags (e.g. videos): use the fallbacks
    final artistDir = folder(_clean(artist, song.artist));
    final albumDir = folder('$artistDir/${_clean(album, song.album)}');
    final ext = p.extension(song.path);
    final songName = _clean(title, song.title);
    final base = flat ? songName : '$albumDir/$songName';
    var name = '$base$ext';
    for (var n = 2; !used.add(name.toLowerCase()); n++) {
      name = '$base ($n)$ext';
    }
    // STORE: music is already compressed, so just pack it (much faster).
    await Future.sync(() => enc.addFile(file, name, ZipFileEncoder.STORE));
    added++;
  }
  await Future.sync(enc.close);
  progress.send(songs.length);
  return added;
}

Future<int> _zipInBackground(
        String zipPath, List<_Song> songs, bool flat, SendPort progress) =>
    Isolate.run(() => _writeZip(zipPath, songs, flat, progress));

/// Returns true when the zip was saved.
/// [name] = the zip's file name, without ".zip".
/// [flat] = no folders, every song at the top of the zip.
Future<bool> exportSongs(BuildContext context, List<TrackRef> refs,
    {required String name,
    required ImageProvider cover,
    Rect? from,
    bool flat = false}) async {
  if (_exporting || refs.isEmpty) return false;
  _exporting = true;
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  Directory? work;
  ExportMagic? magic;
  final port = ReceivePort();
  try {
    final show = magic = ExportMagic.show(context,
        name: name,
        songs: [for (final r in refs) r.track.title],
        cover: cover,
        from: from);
    port.listen((n) => show.done.value = n as int);
    work = await (await getTemporaryDirectory()).createTemp('export');
    final fileName = _zipName(name);
    final zipPath = p.join(work.path, fileName);
    final count = await _zipInBackground(zipPath, [
      for (final r in refs)
        (
          path: r.track.path,
          title: r.track.title,
          artist: r.album.artist,
          album: 'Unknown Album',
        )
    ], flat, port.sendPort);
    if (count == 0) {
      say('The song files could not be found.');
      return false;
    }
    // Small exports are done in a blink: let the animation finish first.
    show.done.value = refs.length;
    await show.ready;

    final bool saved;
    if (Platform.isAndroid) {
      // Copied natively: the zip never has to fit in memory.
      saved = await const MethodChannel('mixtapezz/app').invokeMethod<bool>(
              'saveFile', {'path': zipPath, 'name': fileName}) ??
          false;
    } else {
      final target = await FilePicker.platform.saveFile(
        dialogTitle: 'Save songs',
        fileName: fileName,
        type: FileType.any,
        bytes: Platform.isIOS ? await File(zipPath).readAsBytes() : null,
      );
      if (target != null && !Platform.isIOS) await File(zipPath).copy(target);
      saved = target != null;
    }
    magic = null;
    await show.close(
        saved ? 'Exported $count ${count == 1 ? 'song' : 'songs'}' : null);
    return saved;
  } catch (e) {
    say('Could not export: $e');
    return false;
  } finally {
    port.close();
    await magic?.close();
    _exporting = false;
    try {
      await work?.delete(recursive: true);
    } catch (_) {}
  }
}
