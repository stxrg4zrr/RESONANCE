/// "Export" (selection mode and tape page): packs songs into one .zip
/// named from each file's own tags. Playlists are laid out as
/// Artist / Album / Song; a tape is just the songs.
library;

import 'dart:io';
import 'dart:isolate';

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

/// Runs in a background isolate so the screen stays smooth.
Future<int> _writeZip(String zipPath, List<_Song> songs, bool flat) async {
  final enc = ZipFileEncoder()..create(zipPath);
  final used = <String>{};
  // "Playboi Carti" and "playboi carti" go into the same folder.
  final folders = <String, String>{};
  String folder(String path) =>
      folders.putIfAbsent(path.toLowerCase(), () => path);
  var added = 0;
  for (final song in songs) {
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
  return added;
}

Future<int> _zipInBackground(String zipPath, List<_Song> songs, bool flat) =>
    Isolate.run(() => _writeZip(zipPath, songs, flat));

/// Returns true when the zip was saved.
/// [flat] = no folders, every song at the top of the zip.
Future<bool> exportSongs(BuildContext context, List<TrackRef> refs,
    {bool flat = false}) async {
  if (_exporting || refs.isEmpty) return false;
  _exporting = true;
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  Directory? work;
  try {
    say('Preparing zip...');
    work = await (await getTemporaryDirectory()).createTemp('export');
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final fileName = 'resonance_songs_$stamp.zip';
    final zipPath = p.join(work.path, fileName);
    final count = await _zipInBackground(zipPath, [
      for (final r in refs)
        (
          path: r.track.path,
          title: r.track.title,
          artist: r.album.artist,
          album: 'Unknown Album',
        )
    ], flat);
    if (count == 0) {
      say('The song files could not be found.');
      return false;
    }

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
    messenger.hideCurrentSnackBar();
    if (saved) say('Exported $count ${count == 1 ? 'song' : 'songs'}');
    return saved;
  } catch (e) {
    say('Could not export: $e');
    return false;
  } finally {
    _exporting = false;
    try {
      await work?.delete(recursive: true);
    } catch (_) {}
  }
}
