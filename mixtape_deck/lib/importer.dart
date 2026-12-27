import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive_io.dart' hide ZLibDecoder;
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'text_fix.dart';

const _audioExt = {
  '.mp3', '.m4a', '.m4b', '.m4r', '.aac', '.adts', '.wav', '.wave', '.flac', //
  '.ogg', '.oga', '.opus', '.amr', '.awb', '.mka', '.aif', '.aiff', '.mid',
  '.midi', '.mp2', '.weba',
};
const _videoExt = {'.mp4', '.mov', '.m4v', '.mkv', '.webm', '.3gp'};
const _imageExt = {'.jpg', '.jpeg', '.jpe', '.png', '.webp', '.bmp', '.gif'};
const _subExt = {'.srt', '.vtt'};
const _coverNames = ['cover', 'folder', 'front', 'album', 'artwork'];

/// File types the importer pulls out of a zip. Everything else (txt, nfo,
/// pdf, thumbs.db ...) is ignored, which also makes big tapes faster.
final Set<String> _wantedExt = {
  ..._audioExt,
  ..._videoExt,
  ..._imageExt,
  ..._subExt,
};

/// Used by the library to tell a video file from a zip.
bool isVideoFileName(String name) =>
    _videoExt.contains(p.extension(name).toLowerCase());

/// A loose music file (mp3, m4a, flac, ogg ...), not a zip.
bool isAudioFileName(String name) =>
    _audioExt.contains(p.extension(name).toLowerCase());

/// Everything "Import Files" accepts: zip tapes, videos and loose music files.
bool isImportableFileName(String name) =>
    p.extension(name).toLowerCase() == '.zip' ||
    isVideoFileName(name) ||
    isAudioFileName(name);

class CancelToken {
  bool cancelled = false;
  void cancel() => cancelled = true;
}

class ImportException implements Exception {
  ImportException(
    this.message, {
    this.noSpace = false,
    this.cancelled = false,
    this.retry = true,
  });
  final String message;

  /// The phone storage is full: no point trying more tapes.
  final bool noSpace;
  final bool cancelled;

  /// false = a second extraction method would not help (not a zip, no audio...)
  final bool retry;
  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------
// Worker plumbing: every heavy step runs in its own isolate that the app can
// kill. If a worker stops reporting progress it is killed and the tape is
// skipped, so nothing can ever hang the import.
// ---------------------------------------------------------------------------

/// Sends a tiny "still alive" ping to the app (at most 4 per second).
class _Hb {
  _Hb(this.port);
  final SendPort? port;
  final Stopwatch _sw = Stopwatch()..start();
  int _last = -1000;
  void beat() {
    final t = _sw.elapsedMilliseconds;
    if (t - _last >= 250) {
      _last = t;
      port?.send(0);
    }
  }
}

Future<Map<String, dynamic>> _runWorker(
  void Function(List<Object?>) entry,
  List<Object?> args, {
  Duration stall = const Duration(seconds: 45),
  Duration maxTotal = const Duration(minutes: 40),
  CancelToken? cancel,
}) async {
  final result = ReceivePort();
  final errors = ReceivePort();
  final exits = ReceivePort();
  final done = Completer<Map<String, dynamic>>();
  final started = DateTime.now();
  var last = started;
  Isolate? iso;
  Timer? timer;

  void finish({Map<String, dynamic>? ok, ImportException? err}) {
    if (done.isCompleted) return;
    timer?.cancel();
    try {
      iso?.kill(priority: Isolate.immediate);
    } catch (_) {}
    result.close();
    errors.close();
    exits.close();
    if (err != null) {
      done.completeError(err);
    } else {
      done.complete(ok ?? <String, dynamic>{});
    }
  }

  result.listen((dynamic m) {
    last = DateTime.now();
    if (m is List && m.isNotEmpty) {
      if (m[0] == 'ok') {
        finish(ok: Map<String, dynamic>.from(m[1] as Map));
      } else if (m[0] == 'err') {
        finish(
          err: ImportException(
            m[1].toString(),
            noSpace: m.length > 2 && m[2] == true,
            retry: !(m.length > 3 && m[3] == false),
          ),
        );
      }
    }
  });
  errors.listen((dynamic e) {
    finish(err: ImportException('The unzipper crashed on this file'));
  });
  exits.listen((dynamic _) {
    // The result message (if any) is always processed before this fires.
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      finish(err: ImportException('The unzipper stopped unexpectedly'));
    });
  });
  timer = Timer.periodic(const Duration(seconds: 1), (_) {
    final now = DateTime.now();
    if (cancel != null && cancel.cancelled) {
      finish(
          err: ImportException('Skipped', cancelled: true, retry: false));
    } else if (now.difference(last) > stall) {
      finish(
          err: ImportException(
              'Got stuck (no progress for ${stall.inSeconds}s), skipped'));
    } else if (now.difference(started) > maxTotal) {
      finish(err: ImportException('Took too long, skipped'));
    }
  });

  try {
    iso = await Isolate.spawn<List<Object?>>(
      entry,
      <Object?>[result.sendPort, ...args],
      onError: errors.sendPort,
      onExit: exits.sendPort,
      errorsAreFatal: true,
    );
  } catch (e) {
    finish(err: ImportException('Could not start the unzipper: $e'));
  }
  return done.future;
}

// ---------------------------------------------------------------------------
// Zip reader. Streams every file to disk (big videos never fill the memory),
// uses the phone's native zlib (fast), and copes with:
//   zip64 / huge archives, non-UTF-8 and very long names, self-extracting
//   prefixes, damaged or missing central directory (truncated copies), files
//   that fail halfway (kept if mostly there), unsupported/encrypted entries
//   (skipped, the rest still imported).
// ---------------------------------------------------------------------------

class _NoCentral implements Exception {}

class _ZEntry {
  _ZEntry(this.name, this.flags, this.method, this.compSize, this.size,
      this.localOff);
  final String name;
  final int flags;
  final int method;
  int compSize;
  int size;
  int localOff;
}

class _CountSink implements Sink<List<int>> {
  _CountSink(this.raf);
  final RandomAccessFile raf;
  int count = 0;
  @override
  void add(List<int> data) {
    raf.writeFromSync(data);
    count += data.length;
  }

  @override
  void close() {}
}

int _u16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
int _u32(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
int _u64(Uint8List b, int o) => _u32(b, o) | (_u32(b, o + 4) << 32);

String _decodeName(Uint8List raw) {
  try {
    return utf8.decode(raw);
  } catch (_) {
    return latin1.decode(raw);
  }
}

String _clip(String s, bool isFile) {
  if (utf8.encode(s).length <= 150) return s;
  var ext = '';
  var stem = s;
  if (isFile) {
    final i = s.lastIndexOf('.');
    if (i > 0 && s.length - i <= 8) {
      ext = s.substring(i);
      stem = s.substring(0, i);
    }
  }
  final runes = stem.runes.toList();
  while (runes.isNotEmpty &&
      utf8.encode(String.fromCharCodes(runes)).length > 140) {
    runes.removeLast();
  }
  return String.fromCharCodes(runes) + ext;
}

String _cleanPart(String s, bool isFile) {
  var t = s.replaceAll(RegExp('[\u0000-\u001F<>:"|?*]'), '_');
  t = t.replaceAll(RegExp(r'[. ]+$'), isFile ? '' : '_');
  if (t.isEmpty) t = '_';
  return _clip(t, isFile);
}

/// Safe relative path for a zip entry, or null when we do not want it
/// (folders, junk, files that are not audio / video / pictures / subtitles).
String? _safeRelative(String name, Set<String> used) {
  final n = name.replaceAll('\\', '/');
  if (n.endsWith('/')) return null;
  if (n.contains('__MACOSX')) return null;
  final parts = n.split('/').where((x) => x.isNotEmpty && x != '.' && x != '..').toList();
  if (parts.isEmpty) return null;
  if (parts.last.startsWith('._')) return null;
  if (!_wantedExt.contains(p.extension(parts.last).toLowerCase())) return null;
  for (var i = 0; i < parts.length; i++) {
    parts[i] = _cleanPart(parts[i], i == parts.length - 1);
  }
  var rel = parts.join('/');
  var k = 1;
  while (!used.add(rel.toLowerCase())) {
    final last = parts.last;
    final dot = last.lastIndexOf('.');
    final renamed = dot > 0
        ? '${last.substring(0, dot)}_$k${last.substring(dot)}'
        : '${last}_$k';
    rel = [...parts.sublist(0, parts.length - 1), renamed].join('/');
    k++;
  }
  return rel;
}

void _checkNotOtherArchive(Uint8List h) {
  if (h.length >= 4 && h[0] == 0x52 && h[1] == 0x61 && h[2] == 0x72 && h[3] == 0x21) {
    throw ImportException(
        'This is a RAR file, not a zip. Re-compress it as .zip first.',
        retry: false);
  }
  if (h.length >= 4 && h[0] == 0x37 && h[1] == 0x7A && h[2] == 0xBC && h[3] == 0xAF) {
    throw ImportException(
        'This is a 7z file, not a zip. Re-compress it as .zip first.',
        retry: false);
  }
  if (h.length >= 2 && h[0] == 0x1F && h[1] == 0x8B) {
    throw ImportException(
        'This is a tar.gz / gzip file, not a zip. Re-compress it as .zip first.',
        retry: false);
  }
}

/// Reads the zip's table of contents. Throws [_NoCentral] if it is missing.
List<_ZEntry> _readCentral(RandomAccessFile raf, int len) {
  if (len < 22) throw _NoCentral();
  final tailLen = math.min(len, 65535 + 22 + 20 + 8);
  final tailStart = len - tailLen;
  raf.setPositionSync(tailStart);
  final tail = raf.readSync(tailLen);

  var eocd = -1;
  for (var i = tail.length - 22; i >= 0; i--) {
    if (tail[i] == 0x50 &&
        tail[i + 1] == 0x4b &&
        tail[i + 2] == 0x05 &&
        tail[i + 3] == 0x06) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw _NoCentral();

  var cdSize = _u32(tail, eocd + 12);
  var cdOff = _u32(tail, eocd + 16);
  var cdEnd = tailStart + eocd;

  // zip64 (more than 65535 files or > 4 GB)
  if (eocd >= 20 && _u32(tail, eocd - 20) == 0x07064b50) {
    final z64 = _u64(tail, eocd - 20 + 8);
    if (z64 >= 0 && z64 + 56 <= len) {
      raf.setPositionSync(z64);
      final z = raf.readSync(56);
      if (z.length >= 56 && _u32(z, 0) == 0x06064b50) {
        cdSize = _u64(z, 40);
        cdOff = _u64(z, 48);
        cdEnd = z64;
      }
    }
  }

  var delta = cdEnd - (cdOff + cdSize);
  if (delta < 0) delta = 0;

  // Find where the central directory really starts (handles zips with extra
  // bytes in front, e.g. self-extracting ones).
  int? start;
  for (final cand in <int>[cdOff + delta, cdOff, cdEnd - cdSize]) {
    if (cand < 0 || cand + 4 > len) continue;
    raf.setPositionSync(cand);
    final sig = raf.readSync(4);
    if (sig.length == 4 && _u32(sig, 0) == 0x02014b50) {
      start = cand;
      break;
    }
  }
  if (start == null) throw _NoCentral();
  if (start != cdOff) delta = start - cdOff;

  final readLen = math.min(math.max(cdSize, 0), len - start);
  raf.setPositionSync(start);
  final cd = raf.readSync(readLen);

  final list = <_ZEntry>[];
  var q = 0;
  while (q + 46 <= cd.length && _u32(cd, q) == 0x02014b50) {
    final flags = _u16(cd, q + 8);
    final method = _u16(cd, q + 10);
    var comp = _u32(cd, q + 20);
    var size = _u32(cd, q + 24);
    final nl = _u16(cd, q + 28);
    final el = _u16(cd, q + 30);
    final cl = _u16(cd, q + 32);
    var lo = _u32(cd, q + 42);
    if (q + 46 + nl + el + cl > cd.length) break;
    final nameBytes = Uint8List.sublistView(cd, q + 46, q + 46 + nl);

    var x = q + 46 + nl;
    final xEnd = x + el;
    while (x + 4 <= xEnd) {
      final id = _u16(cd, x);
      final sz = _u16(cd, x + 2);
      var d = x + 4;
      if (id == 1) {
        if (size == 0xFFFFFFFF && d + 8 <= xEnd) {
          size = _u64(cd, d);
          d += 8;
        }
        if (comp == 0xFFFFFFFF && d + 8 <= xEnd) {
          comp = _u64(cd, d);
          d += 8;
        }
        if (lo == 0xFFFFFFFF && d + 8 <= xEnd) {
          lo = _u64(cd, d);
          d += 8;
        }
      }
      x += 4 + sz;
    }

    list.add(_ZEntry(_decodeName(nameBytes), flags, method, comp, size, lo + delta));
    q += 46 + nl + el + cl;
  }
  if (list.isEmpty) throw _NoCentral();
  return list;
}

int _findNextHeader(RandomAccessFile raf, int from, int len, _Hb hb) {
  const chunk = 1 << 16;
  var pos = from;
  while (pos + 4 <= len) {
    hb.beat();
    raf.setPositionSync(pos);
    final b = raf.readSync(math.min(chunk + 3, len - pos));
    if (b.length < 4) return -1;
    for (var i = 0; i + 3 < b.length; i++) {
      if (b[i] == 0x50 &&
          b[i + 1] == 0x4b &&
          ((b[i + 2] == 3 && b[i + 3] == 4) || (b[i + 2] == 1 && b[i + 3] == 2))) {
        return pos + i;
      }
    }
    pos += b.length - 3;
  }
  return -1;
}

/// Last resort for zips whose table of contents is missing / damaged
/// (interrupted copies, truncated downloads): walk the file header by header.
List<_ZEntry> _scanLocal(RandomAccessFile raf, int len, _Hb hb) {
  final list = <_ZEntry>[];
  var pos = 0;
  while (pos + 30 <= len) {
    hb.beat();
    raf.setPositionSync(pos);
    final h = raf.readSync(30);
    if (h.length < 30) break;
    if (_u32(h, 0) != 0x04034b50) {
      final nx = _findNextHeader(raf, pos + 1, len, hb);
      if (nx < 0) break;
      raf.setPositionSync(nx);
      final sig = raf.readSync(4);
      if (sig.length == 4 && _u32(sig, 0) == 0x04034b50) {
        pos = nx;
      } else {
        break; // reached the central directory
      }
      continue;
    }
    final flags = _u16(h, 6);
    final method = _u16(h, 8);
    var comp = _u32(h, 18);
    var size = _u32(h, 22);
    final nl = _u16(h, 26);
    final el = _u16(h, 28);
    if (pos + 30 + nl + el > len) break;
    final nameBytes = raf.readSync(nl);
    final extra = raf.readSync(el);
    var x = 0;
    while (x + 4 <= extra.length) {
      final id = _u16(extra, x);
      final sz = _u16(extra, x + 2);
      var d = x + 4;
      if (id == 1) {
        if (size == 0xFFFFFFFF && d + 8 <= extra.length) {
          size = _u64(extra, d);
          d += 8;
        }
        if (comp == 0xFFFFFFFF && d + 8 <= extra.length) {
          comp = _u64(extra, d);
          d += 8;
        }
      }
      x += 4 + sz;
    }
    final dataStart = pos + 30 + nl + el;
    var end = dataStart + comp;
    if ((flags & 8) != 0 && comp == 0) {
      final nx = _findNextHeader(raf, dataStart, len, hb);
      end = nx < 0 ? len : nx;
      comp = end - dataStart;
      if (comp >= 16) {
        raf.setPositionSync(end - 16);
        final dd = raf.readSync(16);
        if (dd.length == 16 && _u32(dd, 0) == 0x08074b50) comp -= 16;
      }
    }
    list.add(_ZEntry(_decodeName(nameBytes), flags, method, comp, size, pos));
    pos = end > pos ? end : dataStart;
  }
  return list;
}

bool _isNoSpace(Object e) =>
    e is FileSystemException && (e.osError?.errorCode == 28);

/// Writes one entry to disk. Returns the number of bytes written.
/// A file that breaks halfway is kept when at least ~1 KB came out (a song
/// that is cut short still plays); otherwise it is removed and the error thrown.
int _extractOne(RandomAccessFile raf, int len, _ZEntry e, String outPath, _Hb hb) {
  raf.setPositionSync(e.localOff);
  final lh = raf.readSync(30);
  if (lh.length < 30 || _u32(lh, 0) != 0x04034b50) {
    throw const FormatException('bad local header');
  }
  final dataStart = e.localOff + 30 + _u16(lh, 26) + _u16(lh, 28);
  var remaining = e.compSize;
  if (dataStart + remaining > len) remaining = math.max(0, len - dataStart);

  final outFile = File(outPath);
  outFile.parent.createSync(recursive: true);
  final out = outFile.openSync(mode: FileMode.write);
  var written = 0;
  Object? failure;
  try {
    raf.setPositionSync(dataStart);
    if (e.method == 0) {
      while (remaining > 0) {
        final chunk = raf.readSync(math.min(remaining, 262144));
        if (chunk.isEmpty) break;
        out.writeFromSync(chunk);
        written += chunk.length;
        remaining -= chunk.length;
        hb.beat();
      }
    } else {
      final sink = _CountSink(out);
      final conv = ZLibDecoder(raw: true).startChunkedConversion(sink);
      try {
        while (remaining > 0) {
          final chunk = raf.readSync(math.min(remaining, 262144));
          if (chunk.isEmpty) break;
          conv.add(chunk);
          remaining -= chunk.length;
          hb.beat();
        }
        conv.close();
      } catch (err) {
        failure = err;
      }
      written = sink.count;
    }
  } catch (err) {
    failure = err;
  } finally {
    try {
      out.closeSync();
    } catch (_) {}
  }

  if (failure != null) {
    if (_isNoSpace(failure) || written < 1024) {
      try {
        outFile.deleteSync();
      } catch (_) {}
      if (_isNoSpace(failure)) {
        throw ImportException(
            'Not enough free storage on the phone. Free some space and try again.',
            noSpace: true,
            retry: false);
      }
      throw failure;
    }
    return written; // partly extracted: keep what we have
  }
  if (written == 0) {
    try {
      outFile.deleteSync();
    } catch (_) {}
  }
  return written;
}

Map<String, dynamic> _extractAll(String zipPath, String dest, _Hb hb) {
  final raf = File(zipPath).openSync();
  try {
    final len = raf.lengthSync();
    if (len < 22) {
      throw ImportException('The file is empty or too small to be a zip',
          retry: false);
    }
    raf.setPositionSync(0);
    _checkNotOtherArchive(raf.readSync(8));

    List<_ZEntry> entries;
    var salvaged = false;
    try {
      entries = _readCentral(raf, len);
    } catch (_) {
      entries = _scanLocal(raf, len, hb);
      salvaged = true;
    }
    if (entries.isEmpty) {
      throw ImportException('This does not look like a valid zip file',
          retry: false);
    }

    final used = <String>{};
    final notes = <String>[];
    var ok = 0;
    var wanted = 0;
    var skipped = 0;
    for (final e in entries) {
      hb.beat();
      final rel = _safeRelative(e.name, used);
      if (rel == null) continue;
      wanted++;
      if (e.flags & 1 != 0) {
        skipped++;
        if (notes.length < 10) notes.add('${p.basename(rel)}: password-protected');
        continue;
      }
      if (e.method != 0 && e.method != 8) {
        skipped++;
        if (notes.length < 10) notes.add('${p.basename(rel)}: unsupported compression');
        continue;
      }
      try {
        _extractOne(raf, len, e, p.join(dest, rel), hb);
        ok++;
      } on ImportException {
        rethrow;
      } catch (_) {
        skipped++;
        if (notes.length < 10) notes.add('${p.basename(rel)}: damaged');
      }
    }
    if (wanted == 0) {
      throw ImportException('No playable audio or video files in that zip',
          retry: false);
    }
    if (ok == 0) {
      throw ImportException(
          'None of the files could be extracted (the zip looks damaged)');
    }
    return <String, dynamic>{
      'files': ok,
      'skipped': skipped,
      'notes': notes,
      'salvaged': salvaged,
    };
  } finally {
    try {
      raf.closeSync();
    } catch (_) {}
  }
}

void _sendError(SendPort send, Object e) {
  if (e is ImportException) {
    send.send(<Object?>['err', e.message, e.noSpace, e.retry]);
  } else if (_isNoSpace(e)) {
    send.send(<Object?>[
      'err',
      'Not enough free storage on the phone. Free some space and try again.',
      true,
      false
    ]);
  } else {
    send.send(<Object?>['err', e.toString(), false, true]);
  }
}

/// Worker 1: fast streaming extractor.
void _extractWorker(List<Object?> m) {
  final send = m[0] as SendPort;
  try {
    final r = _extractAll(m[1] as String, m[2] as String, _Hb(send));
    send.send(<Object?>['ok', r]);
  } catch (e) {
    _sendError(send, e);
  }
}

/// Worker 2 (second chance): a different, independent reader (package:archive).
Future<void> _extractWorkerArchive(List<Object?> m) async {
  final send = m[0] as SendPort;
  final zipPath = m[1] as String;
  final dest = m[2] as String;
  final hb = _Hb(send);
  InputFileStream? input;
  try {
    input = InputFileStream(zipPath);
    final archive = ZipDecoder().decodeBuffer(input);
    final used = <String>{};
    var ok = 0;
    var skipped = 0;
    var wanted = 0;
    for (final f in archive.files) {
      hb.beat();
      if (!f.isFile) continue;
      final rel = _safeRelative(f.name, used);
      if (rel == null) continue;
      wanted++;
      try {
        final dynamic c = f.content;
        if (c is List<int> && c.isNotEmpty) {
          final file = File(p.join(dest, rel));
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(c);
          ok++;
        } else {
          skipped++;
        }
      } catch (e) {
        if (_isNoSpace(e)) rethrow;
        skipped++;
      }
    }
    if (wanted == 0) {
      throw ImportException('No playable audio or video files in that zip',
          retry: false);
    }
    if (ok == 0) {
      throw ImportException('None of the files could be extracted');
    }
    send.send(<Object?>[
      'ok',
      <String, dynamic>{
        'files': ok,
        'skipped': skipped,
        'notes': <String>[],
        'salvaged': false,
      }
    ]);
  } catch (e) {
    _sendError(send, e);
  } finally {
    try {
      await input?.close();
    } catch (_) {}
  }
}

// ---------------------------------------------------------------------------
// Scanning the extracted folder (tags, cover, track order)
// ---------------------------------------------------------------------------

T? _try<T>(T? Function() f) {
  try {
    return f();
  } catch (_) {
    return null;
  }
}

class _Entry {
  _Entry(this.file, this.title, this.number, this.disc);
  final File file;
  final String title;
  final int number;
  final int disc;
}

/// Disc number from a folder name like "Disc 2", "CD2", "Disk 1" (relative
/// to the extracted album folder). Returns null when there is none.
int? _discFromPath(String path, String root) {
  try {
    final rel = p.relative(p.dirname(path), from: root);
    for (final part in p.split(rel)) {
      final m = RegExp(r'(?:^|[\s_\-\[\(])(?:disc|disk|cd)\s*[_\-]?\s*0*(\d{1,2})(?:$|[\s_\-\]\)])',
              caseSensitive: false)
          .firstMatch(part);
      if (m != null) return int.tryParse(m.group(1)!);
    }
  } catch (_) {}
  return null;
}

bool _junk(File f) {
  final n = p.basename(f.path);
  return n.startsWith('._') || f.path.contains('__MACOSX');
}

String _titleFromFilename(String path) {
  var t = p.basenameWithoutExtension(path).replaceAll('_', ' ');
  t = t.replaceFirst(RegExp(r'^\d+\s*[.\-]*\s*'), '');
  return t.trim().isEmpty ? p.basenameWithoutExtension(path) : t.trim();
}

String? _pickCover(List<File> images) {
  if (images.isEmpty) return null;
  for (final key in _coverNames) {
    for (final f in images) {
      if (p.basenameWithoutExtension(f.path).toLowerCase().contains(key)) {
        return f.path;
      }
    }
  }
  return images.first.path;
}

/// args = [destDir, displayName, id]. Reads tags + cover and returns the
/// album as JSON. With readTags = false it only uses file names (used as a
/// safe second try if tag reading ever gets stuck).
Map<String, dynamic> _scanAlbum(List<String> args,
    {_Hb? hb, bool readTags = true}) {
  final dest = args[0];
  final displayName = args[1];
  final id = args[2];

  final all = <File>[];
  try {
    for (final e in Directory(dest).listSync(recursive: true, followLinks: false)) {
      if (e is File && !_junk(e)) all.add(e);
    }
  } catch (_) {}

  final media = all.where((f) {
    final e = p.extension(f.path).toLowerCase();
    return _audioExt.contains(e) || _videoExt.contains(e);
  }).toList()
    ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));

  if (media.isEmpty) {
    throw ImportException('No playable audio or video files in that zip',
        retry: false);
  }

  final images = all
      .where((f) => _imageExt.contains(p.extension(f.path).toLowerCase()))
      .toList()
    ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));

  final entries = <_Entry>[];
  Uint8List? art;
  String? artistTag;
  String? albumTag;

  for (final f in media) {
    hb?.beat();
    String? title;
    int? no;
    int? discNo;
    final isVideo = _videoExt.contains(p.extension(f.path).toLowerCase());
    if (readTags && !isVideo) {
      try {
        final dynamic md = readMetadata(f, getImage: art == null);
        title = _try<String>(() => md.title as String?);
        no = _try<int>(() => md.trackNumber as int?);
        discNo = _try<int>(() => md.discNumber as int?);
        final artist = _try<String>(() => md.artist as String?);
        final album = _try<String>(() => md.album as String?);
        title = title == null ? null : fixTagText(title);
        if (artistTag == null && artist != null && fixTagText(artist).isNotEmpty) {
          artistTag = fixTagText(artist);
        }
        if (albumTag == null && album != null && fixTagText(album).isNotEmpty) {
          albumTag = fixTagText(album);
        }
        if (art == null) {
          final pics = _try<List>(() => md.pictures as List?);
          if (pics != null && pics.isNotEmpty) {
            final b = pics.first.bytes;
            if (b is List<int> && b.isNotEmpty) art = Uint8List.fromList(b);
          }
        }
      } catch (_) {}
    }
    entries.add(_Entry(
      f,
      (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : _titleFromFilename(f.path),
      no ?? 0,
      (discNo != null && discNo > 0)
          ? discNo
          : (_discFromPath(f.path, dest) ?? 1),
    ));
  }

  entries.sort((a, b) {
    if (a.disc != b.disc) return a.disc.compareTo(b.disc);
    final an = a.number == 0 ? 99999 : a.number;
    final bn = b.number == 0 ? 99999 : b.number;
    if (an != bn) return an.compareTo(bn);
    return a.file.path.toLowerCase().compareTo(b.file.path.toLowerCase());
  });

  String? coverPath = _pickCover(images);
  if (coverPath == null && art != null) {
    try {
      final cf = File(p.join(dest, 'cover_embedded.jpg'));
      cf.writeAsBytesSync(art);
      coverPath = cf.path;
    } catch (_) {}
  }

  final tracks = <Track>[];
  final multiDisc = entries.map((e) => e.disc).toSet().length > 1;
  var discCount = 0;
  var lastDisc = -1;
  for (var i = 0; i < entries.length; i++) {
    final e = entries[i];
    if (e.disc != lastDisc) {
      lastDisc = e.disc;
      discCount = 0;
    }
    discCount++;
    tracks.add(Track(
      id: '${id}_$i',
      title: e.title,
      path: e.file.path,
      number: multiDisc ? discCount : i + 1,
      disc: e.disc,
      isVideo: _videoExt.contains(p.extension(e.file.path).toLowerCase()),
    ));
  }

  return Album(
    id: id,
    title: albumTag ??
        p.basenameWithoutExtension(displayName).replaceAll('_', ' ').trim(),
    artist: artistTag ?? 'Unknown Artist',
    dirPath: dest,
    coverPath: coverPath,
    tracks: tracks,
  ).toJson();
}

void _scanWorker(List<Object?> m) {
  final send = m[0] as SendPort;
  try {
    final r = _scanAlbum(
      <String>[m[1] as String, m[2] as String, m[3] as String],
      hb: _Hb(send),
      readTags: m[4] as bool,
    );
    send.send(<Object?>['ok', r]);
  } catch (e) {
    _sendError(send, e);
  }
}

// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Loose music files (mp3, m4a, flac ...): each album tag becomes one tape.
// ---------------------------------------------------------------------------

/// Reads the tags of one file. Runs in its own isolate (Isolate.run) so a
/// broken file can never freeze the app.
Map<String, dynamic> _readOneTags(String path) {
  final out = <String, dynamic>{};
  try {
    final dynamic md = readMetadata(File(path), getImage: true);
    String? clean(String? v) {
      if (v == null) return null;
      final t = fixTagText(v).trim();
      return t.isEmpty ? null : t;
    }

    out['title'] = clean(_try<String>(() => md.title as String?));
    out['artist'] = clean(_try<String>(() => md.artist as String?));
    out['album'] = clean(_try<String>(() => md.album as String?));
    out['no'] = _try<int>(() => md.trackNumber as int?);
    out['disc'] = _try<int>(() => md.discNumber as int?);
    final pics = _try<List>(() => md.pictures as List?);
    if (pics != null && pics.isNotEmpty) {
      final b = pics.first.bytes;
      if (b is List<int> && b.isNotEmpty) out['art'] = Uint8List.fromList(b);
    }
  } catch (_) {}
  return out;
}

class _AudioInfo {
  _AudioInfo(this.path, this.name, this.source, this.tags);
  final String path;
  final String name;
  final String source; // "file name|size" (to skip the same file twice)
  final Map<String, dynamic> tags;

  String? get title => tags['title'] as String?;
  String? get artist => tags['artist'] as String?;
  String? get album => tags['album'] as String?;
  int get no => (tags['no'] as int?) ?? 0;
  int get disc => ((tags['disc'] as int?) ?? 0) > 0 ? tags['disc'] as int : 1;
  Uint8List? get art => tags['art'] as Uint8List?;
}

/// What an audio import did.
class AudioImportResult {
  final List<Album> added = []; // new tapes
  final List<Album> changed = []; // existing tapes that got more songs
  final List<String> failures = [];
  int duplicates = 0;
}

int _lastAudioId = 0;

void _resetDir(String path) {
  try {
    final d = Directory(path);
    if (d.existsSync()) d.deleteSync(recursive: true);
    d.createSync(recursive: true);
  } catch (_) {}
}

class Importer {
  /// Imports loose music files. Songs with the same ALBUM tag become one tape
  /// named after that tag (artist from the ARTIST tag, cover from the picture
  /// inside the file). A song without an album tag becomes its own tape named
  /// after its title tag (or its file name). Songs whose album tag matches a
  /// tape that was imported this way before are added to that tape.
  static Future<AudioImportResult> importAudioFiles(
    List<MapEntry<String, String>> files, {
    Set<String>? knownSources,
    Album? Function(String title, String artist)? findExisting,
    void Function(int done, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    final res = AudioImportResult();
    final docs = await getApplicationDocumentsDirectory();

    // 1) tags
    final infos = <_AudioInfo>[];
    for (var i = 0; i < files.length; i++) {
      if (cancel?.cancelled == true) break;
      onProgress?.call(i, files.length);
      final f = files[i];
      var size = 0;
      try {
        size = File(f.key).lengthSync();
      } catch (_) {}
      final src = '${f.value}|$size';
      if (size > 0 && (knownSources?.contains(src) ?? false)) {
        res.duplicates++;
        continue;
      }
      Map<String, dynamic> tags = {};
      try {
        final path = f.key;
        tags = await Isolate.run(() => _readOneTags(path))
            .timeout(const Duration(seconds: 25));
      } catch (_) {} // unreadable tags: the file name is used instead
      infos.add(_AudioInfo(f.key, f.value, src, tags));
    }

    // 2) one tape per music file
    final groups = <String, List<_AudioInfo>>{};
    for (final it in infos) {
      // every music file becomes its own tape, named after the song
      final key = 'f:${it.path}';
      groups.putIfAbsent(key, () => []).add(it);
    }

    // 3) build / extend the tapes
    for (final e in groups.entries) {
      if (cancel?.cancelled == true) break;
      final list = e.value
        ..sort((a, b) {
          if (a.disc != b.disc) return a.disc.compareTo(b.disc);
          final an = a.no == 0 ? 99999 : a.no;
          final bn = b.no == 0 ? 99999 : b.no;
          if (an != bn) return an.compareTo(bn);
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      final first = list.first;
      final isAlbum = e.key.startsWith('a:');
      final tapeTitle = isAlbum
          ? first.album!
          : (first.title ?? _titleFromFilename(first.name));
      final artist = list
              .map((x) => x.artist)
              .firstWhere((x) => x != null, orElse: () => null) ??
          'Unknown Artist';

      final existing = isAlbum ? findExisting?.call(tapeTitle, artist) : null;
      String id;
      String dest;
      if (existing != null) {
        id = existing.id;
        dest = existing.dirPath;
      } else {
        var n = DateTime.now().microsecondsSinceEpoch;
        if (n <= _lastAudioId) n = _lastAudioId + 1;
        _lastAudioId = n;
        id = n.toString();
        dest = p.join(docs.path, 'tapes', id);
      }
      await Directory(dest).create(recursive: true);

      var nextIdx = 0;
      if (existing != null) {
        for (final t in existing.tracks) {
          final k = int.tryParse(t.id.split('_').last) ?? -1;
          if (k >= nextIdx) nextIdx = k + 1;
        }
      }
      final startNumber = existing?.tracks.length ?? 0;
      final tracks = <Track>[];
      final used = <String>{};
      for (final it in list) {
        try {
          final ext = p.extension(it.name).toLowerCase();
          var base = _cleanPart(p.basenameWithoutExtension(it.name), false);
          var target = p.join(dest, _clip('$base$ext', true));
          var dup = 2;
          while (File(target).existsSync() || used.contains(target)) {
            target = p.join(dest, _clip('$base ($dup)$ext', true));
            dup++;
          }
          used.add(target);
          if (it.path.contains('/cache/')) {
            try {
              await File(it.path).rename(target); // our own temporary copy: just move it
            } catch (_) {
              await File(it.path).copy(target);
            }
          } else {
            await File(it.path).copy(target);
          }
          tracks.add(Track(
            id: '${id}_${nextIdx + tracks.length}',
            title: it.title ?? _titleFromFilename(it.name),
            path: target,
            number: startNumber + tracks.length + 1,
            disc: 1,
            isVideo: false,
          ));
        } catch (err) {
          final msg = err.toString().replaceFirst('Exception: ', '');
          res.failures.add('${it.name}: ${_isNoSpace(err) ? 'phone storage is full' : msg}');
        }
      }

      if (tracks.isEmpty) {
        if (existing == null) {
          try {
            await Directory(dest).delete(recursive: true);
          } catch (_) {}
        }
        continue;
      }

      // Cover: the picture inside the first file that has one.
      String? coverPath = existing?.coverPath;
      if (coverPath == null) {
        for (final it in list) {
          final art = it.art;
          if (art == null) continue;
          try {
            final cf = File(p.join(dest, 'cover_embedded.jpg'));
            await cf.writeAsBytes(art);
            coverPath = cf.path;
            break;
          } catch (_) {}
        }
      }

      final srcLines = list.map((x) => x.source).join('\n');
      if (existing != null) {
        existing.tracks.addAll(tracks);
        existing.coverPath ??= coverPath;
        existing.source = '${existing.source}\n$srcLines';
        res.changed.add(existing);
      } else {
        res.added.add(Album(
          id: id,
          title: tapeTitle,
          artist: artist,
          dirPath: dest,
          coverPath: coverPath,
          tracks: tracks,
          source: 'audio\n$srcLines',
        ));
      }
    }
    onProgress?.call(files.length, files.length);
    return res;
  }

  /// Imports one standalone video file (.mp4 / .mov / .m4v).
  static Future<Album> importVideo(String srcPath, String displayName) async {
    final docs = await getApplicationDocumentsDirectory();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final dest = p.join(docs.path, 'tapes', id);
    await Directory(dest).create(recursive: true);
    try {
      final ext = p.extension(displayName).toLowerCase();
      final base = p.basenameWithoutExtension(displayName);
      final target = p.join(dest, '${_clip(base, false)}$ext');
      if (srcPath.contains('/cache/')) {
        try {
          await File(srcPath).rename(target); // our own temporary copy: just move it
        } catch (_) {
          await File(srcPath).copy(target);
        }
      } else {
        await File(srcPath).copy(target);
      }
      var title = fixTagText(base.replaceAll('_', ' '));
      if (title.isEmpty) title = base;
      final track = Track(
        id: '${id}_0',
        title: title,
        path: target,
        number: 1,
        isVideo: true,
      );
      return Album(
        id: id,
        title: title,
        artist: 'Video',
        dirPath: dest,
        tracks: [track],
        hidden: true,
      );
    } catch (e) {
      try {
        await Directory(dest).delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }

  /// Imports one zip. Never hangs: each step runs in a worker that is killed
  /// when it stops making progress, and a second, different method is tried
  /// before giving up. Problems with single files inside a zip are only
  /// reported in [notes]; the tape is still added.
  static Future<Album> importZip(
    String zipPath,
    String displayName, {
    CancelToken? cancel,
    List<String>? notes,
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final dest = p.join(docs.path, 'tapes', id);
    await Directory(dest).create(recursive: true);

    try {
      Map<String, dynamic> ex;
      try {
        ex = await _runWorker(_extractWorker, <Object?>[zipPath, dest],
            cancel: cancel);
      } on ImportException catch (first) {
        if (first.noSpace || first.cancelled || !first.retry) rethrow;
        _resetDir(dest);
        try {
          ex = await _runWorker(_extractWorkerArchive, <Object?>[zipPath, dest],
              stall: const Duration(seconds: 90), cancel: cancel);
        } on ImportException catch (second) {
          if (second.noSpace || second.cancelled) rethrow;
          throw first; // report the first (more precise) reason
        }
      }

      Map<String, dynamic> json;
      try {
        json = await _runWorker(
            _scanWorker, <Object?>[dest, displayName, id, true],
            stall: const Duration(seconds: 40), cancel: cancel);
      } on ImportException catch (e) {
        if (e.cancelled || !e.retry) rethrow;
        json = await _runWorker(
            _scanWorker, <Object?>[dest, displayName, id, false],
            stall: const Duration(seconds: 40), cancel: cancel);
      }

      final skipped = (ex['skipped'] as num?)?.toInt() ?? 0;
      if (notes != null && skipped > 0) {
        final list = (ex['notes'] as List?)?.map((e) => e.toString()).toList() ??
            <String>[];
        notes.add('$displayName: $skipped file(s) skipped'
            '${list.isEmpty ? '' : ' (${list.take(3).join(', ')})'}');
      }
      return Album.fromJson(Map<String, dynamic>.from(json));
    } catch (e) {
      try {
        await Directory(dest).delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }
}
