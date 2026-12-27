/// Reading and writing extended M3U / M3U8 playlists (plain Dart, no Flutter).
library;

import 'dart:convert';

class M3uEntry {
  M3uEntry({
    this.path = '',
    this.artist = '',
    this.album = '',
    this.title = '',
    this.info = '',
    this.seconds = -1,
  });

  final String path;
  final String artist;
  final String album;
  final String title;

  /// The whole #EXTINF text (a title may itself contain " - ").
  final String info;
  final int seconds;
}

class M3uList {
  M3uList(this.name, this.colorValue, this.entries);

  final String? name;
  final int? colorValue;
  final List<M3uEntry> entries;
}

/// UTF-8 first; old .m3u files from computers are often Latin-1.
String decodeM3u(List<int> bytes) {
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    text = latin1.decode(bytes);
  }
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}

String _oneLine(String s) => s.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

String writeM3u(String name, int colorValue, List<M3uEntry> entries) {
  final b = StringBuffer()
    ..writeln('#EXTM3U')
    ..writeln('#PLAYLIST:${_oneLine(name)}')
    ..writeln('#RESONANCE-COLOR:$colorValue');
  for (final e in entries) {
    b
      ..writeln('#EXTART:${_oneLine(e.artist)}')
      ..writeln('#EXTALB:${_oneLine(e.album)}')
      ..writeln('#EXTINF:${e.seconds},${_oneLine(e.artist)} - ${_oneLine(e.title)}')
      ..writeln(_oneLine(e.path));
  }
  return b.toString();
}

M3uList parseM3u(String text) {
  String? name;
  int? color;
  var artist = '', album = '', info = '';
  var seconds = -1;
  final entries = <M3uEntry>[];

  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#PLAYLIST:')) {
      name = line.substring(10).trim();
    } else if (line.startsWith('#RESONANCE-COLOR:')) {
      color = int.tryParse(line.substring(17).trim());
    } else if (line.startsWith('#EXTART:')) {
      artist = line.substring(8).trim();
    } else if (line.startsWith('#EXTALB:')) {
      album = line.substring(8).trim();
    } else if (line.startsWith('#EXTINF:')) {
      final comma = line.indexOf(',');
      if (comma > 0) {
        seconds = int.tryParse(line.substring(8, comma).split(' ').first) ?? -1;
        info = line.substring(comma + 1).trim();
      }
    } else if (!line.startsWith('#')) {
      // "Artist - Title". With #EXTART the artist is known exactly, even
      // when the artist name itself contains " - ".
      var who = artist, title = info;
      if (who.isNotEmpty && info.startsWith('$who - ')) {
        title = info.substring(who.length + 3);
      } else {
        final dash = info.indexOf(' - ');
        if (dash > 0) {
          if (who.isEmpty) who = info.substring(0, dash).trim();
          title = info.substring(dash + 3).trim();
        }
      }
      entries.add(M3uEntry(
          path: line,
          artist: who,
          album: album,
          title: title,
          info: info,
          seconds: seconds));
      artist = album = info = '';
      seconds = -1;
    }
  }
  return M3uList(name, color, entries);
}

/// The last [n] parts of a path or file:// URL, lower case, with "/" slashes.
String pathTail(String path, int n) {
  var s = path.replaceAll('\\', '/');
  if (s.contains('://')) {
    try {
      s = Uri.decodeFull(s);
    } catch (_) {}
  }
  final parts = s.split('/').where((x) => x.isNotEmpty).toList();
  return parts.skip(parts.length > n ? parts.length - n : 0).join('/').toLowerCase();
}
