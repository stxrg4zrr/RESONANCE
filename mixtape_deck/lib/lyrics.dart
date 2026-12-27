/// Lyrics parsing: normal text, or synced lines like `[00:43.73] words`.
class LyricLine {
  const LyricLine(this.ms, this.text);
  final int? ms; // null = plain (not synced) line
  final String text;
}

class ParsedLyrics {
  ParsedLyrics(this.lines, this.synced);
  final List<LyricLine> lines;
  final bool synced;

  /// Index of the line that is being sung at [posMs] (-1 = before the first).
  int activeIndex(int posMs) {
    if (!synced) return -1;
    var lo = 0, hi = lines.length - 1, res = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if ((lines[mid].ms ?? 0) <= posMs) {
        res = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return res;
  }
}

final RegExp _ts = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _meta = RegExp(r'^\s*\[[A-Za-z#]+:[^\]]*\]\s*$');
final RegExp _wordTs = RegExp(r'<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>');

ParsedLyrics parseLyrics(String raw) {
  final timed = <LyricLine>[];
  final plain = <String>[];
  for (final line in raw.replaceAll('\r', '').split('\n')) {
    if (_meta.hasMatch(line)) continue; // [ar:..] [ti:..] tags
    final ms = _ts.allMatches(line).toList();
    if (ms.isEmpty) {
      plain.add(line.replaceAll(_wordTs, '').trim());
      continue;
    }
    final text = line.replaceAll(_ts, '').replaceAll(_wordTs, '').trim();
    if (text.isEmpty) continue;
    for (final m in ms) {
      final min = int.parse(m.group(1)!);
      final sec = int.parse(m.group(2)!);
      final frac = m.group(3);
      final fms = frac == null ? 0 : int.parse(frac.padRight(3, '0').substring(0, 3));
      timed.add(LyricLine((min * 60 + sec) * 1000 + fms, text));
    }
  }
  if (timed.isNotEmpty) {
    timed.sort((a, b) => a.ms!.compareTo(b.ms!));
    return ParsedLyrics(timed, true);
  }
  while (plain.isNotEmpty && plain.last.isEmpty) {
    plain.removeLast();
  }
  while (plain.isNotEmpty && plain.first.isEmpty) {
    plain.removeAt(0);
  }
  return ParsedLyrics([for (final t in plain) LyricLine(null, t)], false);
}

String? _cacheKey;
ParsedLyrics? _cacheVal;

/// Parses once per (track, text).
ParsedLyrics parseLyricsCached(String trackId, String raw) {
  final k = '$trackId|${raw.hashCode}|${raw.length}';
  if (_cacheKey == k && _cacheVal != null) return _cacheVal!;
  _cacheKey = k;
  _cacheVal = parseLyrics(raw);
  return _cacheVal!;
}
