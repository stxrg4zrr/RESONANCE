import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'debug_log.dart';
import 'library_store.dart';
import 'models.dart';

/// "Download lyrics" (Settings): looks up the synced lyrics of every song that
/// has none on lrclib.net, several songs at the same time.
///
/// For each song it searches "[song name] [artist name]", keeps the results
/// whose length is the same as the song's (up to 2 seconds off) and saves the
/// synced lyrics of the closest one. Songs with no match are simply skipped.
///
/// The tapes that were scanned are listed in a queue (Settings). Tapes that
/// still have songs without lyrics would stay there forever, so the queue is
/// wiped [queueLife] after it was started.
class LyricsDownloader extends ChangeNotifier {
  LyricsDownloader(this._store) {
    _loadQueue();
  }

  final LibraryStore _store;

  /// How many songs are looked up at the same time.
  static const int concurrency = 4;

  /// Biggest accepted difference between the song's length and the lyrics' length.
  static const int toleranceSeconds = 2;

  /// The queue list is reset this long after it was started.
  static const Duration queueLife = Duration(hours: 7);

  static const String _prefKey = 'lyricsQueue';

  // ------------------------------------------------------------------ queue

  /// Tape ids in the queue, in the order they were scanned.
  List<String> _queue = [];
  int _startedAt = 0; // ms since epoch of when this queue was created
  Timer? _resetTimer;

  /// Tapes of the queue that still exist.
  List<Album> get queuedAlbums {
    final out = <Album>[];
    for (final id in _queue) {
      final a = _store.albumById(id);
      if (a != null) out.add(a);
    }
    return out;
  }

  /// Songs of the tape that can have lyrics (videos have none).
  static List<Track> songsOf(Album a) =>
      a.tracks.where((t) => !t.isVideo).toList();

  /// (songs that have lyrics, songs on the tape) - the "x out of y" of the queue.
  (int, int) progressOf(Album a) {
    final songs = songsOf(a);
    final done = songs.where((t) => _store.lyricsOf(t.id) != null).length;
    return (done, songs.length);
  }

  // Songs still waiting / being looked up, per tape id.
  final Map<String, int> _pendingByAlbum = {};
  final List<_Job> _jobs = [];
  int _active = 0;

  bool get running => _active > 0 || _jobs.isNotEmpty;

  // Songs being looked up right now, per tape id (at most [concurrency] in total).
  final Map<String, int> _activeByAlbum = {};

  /// True while a song of this tape is being looked up right now (spinner).
  /// Tapes that are only waiting for their turn do not spin.
  bool isWorking(Album a) => (_activeByAlbum[a.id] ?? 0) > 0;

  // Updating the screen (and the whole library) after every single song made
  // the app lag, so changes are announced at most twice a second.
  Timer? _notifyTimer;
  bool _lyricsChanged = false;

  void _notifySoon({bool lyrics = false}) {
    if (lyrics) _lyricsChanged = true;
    if (_notifyTimer != null) return;
    _notifyTimer = Timer(const Duration(milliseconds: 600), _flush);
  }

  void _flush() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    if (_lyricsChanged) {
      _lyricsChanged = false;
      _store.refresh(); // lyrics screens, tape lists...
    }
    notifyListeners();
  }

  void _loadQueue() {
    try {
      final raw = _store.getPref(_prefKey);
      if (raw != null) {
        final m = jsonDecode(raw) as Map;
        _startedAt = (m['startedAt'] as num?)?.toInt() ?? 0;
        _queue = [for (final e in (m['albums'] as List? ?? const [])) e.toString()];
      }
    } catch (_) {}
    _checkExpiry();
  }

  Future<void> _saveQueue() async {
    try {
      if (_queue.isEmpty) {
        await _store.deletePref(_prefKey);
      } else {
        await _store.putPref(
            _prefKey, jsonEncode({'startedAt': _startedAt, 'albums': _queue}));
      }
    } catch (_) {}
  }

  /// Wipes the queue when it is [queueLife] old, otherwise schedules the wipe.
  void _checkExpiry() {
    _resetTimer?.cancel();
    _resetTimer = null;
    if (_queue.isEmpty) return;
    final age = DateTime.now().millisecondsSinceEpoch - _startedAt;
    final left = queueLife.inMilliseconds - age;
    if (left <= 0) {
      _resetQueue();
    } else {
      // Timer.periodic is not needed: one timer for the remaining time. A long
      // timer can be frozen while the phone sleeps, so it is re-checked in
      // [refresh] too (called whenever the Settings screen is built).
      _resetTimer = Timer(Duration(milliseconds: left + 500), _checkExpiry);
    }
  }

  void _resetQueue() {
    _resetTimer?.cancel();
    _resetTimer = null;
    if (running) return; // never wipe the list under a running download
    _queue = [];
    _startedAt = 0;
    _saveQueue();
    notifyListeners();
  }

  /// The "Delete queue" button of Settings: stops the download right now (if
  /// one is running) and clears the list of scanned tapes. Lyrics that were
  /// already found stay.
  bool deleteQueue() {
    final wasRunning = running;
    if (wasRunning) stop();
    _resetQueue();
    return wasRunning;
  }

  // Every job remembers the generation it was queued in. [stop] bumps the
  // number, so jobs that are still in the air notice they were cancelled and
  // leave without touching anything.
  int _gen = 0;

  /// Stops the download immediately: waiting songs are dropped and the
  /// searches that are in progress are aborted.
  void stop() {
    _gen++;
    _jobs.clear();
    _pendingByAlbum.clear();
    _activeByAlbum.clear();
    _active = 0;
    _http?.close(force: true);
    _http = null;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    if (_lyricsChanged) {
      _lyricsChanged = false;
      _store.refresh(); // show the lyrics found so far
    }
    dlog('lyrics download stopped by the user');
    notifyListeners();
  }

  /// Called by the screen: makes sure an expired queue does not show up.
  void refresh() {
    if (_queue.isEmpty) return;
    final age = DateTime.now().millisecondsSinceEpoch - _startedAt;
    if (age >= queueLife.inMilliseconds && !running) {
      _resetQueue();
    }
  }

  // ---------------------------------------------------------------- download

  /// Scans the library and starts looking up the lyrics of every song that has
  /// none. Returns how many songs were queued (0 = nothing to do).
  int start() {
    if (running) return 0;
    final albums = <String>[];
    final jobs = <_Job>[];
    for (final a in _store.allAlbums) {
      if (a.hidden) continue;
      final missing = [
        for (final t in songsOf(a))
          if (_store.lyricsOf(t.id) == null) t
      ];
      if (missing.isEmpty) continue;
      albums.add(a.id);
      for (final t in missing) {
        jobs.add(_Job(a, t, _gen));
      }
    }
    if (jobs.isEmpty) return 0;

    _queue = albums;
    _startedAt = DateTime.now().millisecondsSinceEpoch;
    _saveQueue();
    _checkExpiry();

    for (final j in jobs) {
      _pendingByAlbum[j.album.id] = (_pendingByAlbum[j.album.id] ?? 0) + 1;
    }
    _jobs.addAll(jobs);
    dlog('lyrics download: ${jobs.length} songs on ${albums.length} tapes');
    notifyListeners();
    _pump();
    return jobs.length;
  }

  /// True while songs of this tape are waiting for / being looked up.
  bool isBusy(Album a) => (_pendingByAlbum[a.id] ?? 0) > 0;

  /// Looks up the lyrics of the songs of just this tape that have none (the
  /// "Download lyrics" button of the edit screen). Works even while another
  /// download is running. Returns how many songs were queued (0 = nothing to do
  /// or this tape is already being looked up).
  int startAlbum(Album a) {
    if (isBusy(a)) return 0;
    final missing = [
      for (final t in songsOf(a))
        if (_store.lyricsOf(t.id) == null) t
    ];
    if (missing.isEmpty) return 0;

    // the tape shows up in the Settings queue too
    if (_queue.isEmpty) _startedAt = DateTime.now().millisecondsSinceEpoch;
    if (!_queue.contains(a.id)) _queue = [..._queue, a.id];
    _saveQueue();
    _checkExpiry();

    _pendingByAlbum[a.id] = missing.length;
    for (final t in missing) {
      _jobs.add(_Job(a, t, _gen));
    }
    dlog('lyrics download: ${missing.length} songs on "${a.title}"');
    notifyListeners();
    _pump();
    return missing.length;
  }

  void _pump() {
    while (_active < concurrency && _jobs.isNotEmpty) {
      final job = _jobs.removeAt(0);
      _active++;
      unawaited(_run(job));
    }
  }

  Future<void> _run(_Job job) async {
    _activeByAlbum[job.album.id] = (_activeByAlbum[job.album.id] ?? 0) + 1;
    _notifySoon();
    try {
      await _process(job);
    } catch (e) {
      if (job.gen == _gen) {
        dlog('lyrics download failed for "${job.track.title}": $e');
      }
    } finally {
      if (job.gen == _gen) _finishJob(job);
    }
  }

  void _finishJob(_Job job) {
    {
      _active--;
      final act = (_activeByAlbum[job.album.id] ?? 1) - 1;
      if (act <= 0) {
        _activeByAlbum.remove(job.album.id);
      } else {
        _activeByAlbum[job.album.id] = act;
      }
      final left = (_pendingByAlbum[job.album.id] ?? 1) - 1;
      if (left <= 0) {
        _pendingByAlbum.remove(job.album.id);
      } else {
        _pendingByAlbum[job.album.id] = left;
      }
      if (running) {
        _notifySoon();
      } else {
        _flush(); // finished: show the final state right away
        _checkExpiry();
      }
      _pump();
    }
  }

  Future<void> _process(_Job job) async {
    final t = job.track;
    // the song length is read lazily by the app; make sure it is known
    await _store.ensureAudioDuration(t);
    if (job.gen != _gen) return; // stopped meanwhile
    final ms = t.durationMs ?? 0;
    if (ms <= 0) return; // cannot compare lengths, so no safe match
    final seconds = (ms / 1000).round();

    String? lyrics;
    for (final q in queriesFor(t.title, job.album.artist)) {
      final results = await _search(q, job.gen);
      if (job.gen != _gen) return; // stopped meanwhile
      lyrics = pickSynced(results, seconds);
      if (lyrics != null) break;
    }
    if (lyrics == null || job.gen != _gen) return;
    // the user may have added lyrics by hand while we were searching
    if (_store.lyricsOf(t.id) != null) return;
    await _store.setLyrics(t.id, lyrics, notify: false);
    _notifySoon(lyrics: true);
  }

  /// The searches tried for one song, best first. The first one is exactly
  /// "[song name] [artist name]"; the others only run when it found nothing:
  /// the title without any (...) / [...] part, the first artist alone when the
  /// artist field lists several, and finally the title by itself (the length
  /// check keeps that safe).
  @visibleForTesting
  static List<String> queriesFor(String title, String artist) {
    final out = <String>[];
    void add(String q) {
      q = q.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (q.isNotEmpty && !out.contains(q)) out.add(q);
    }

    final bare = title.replaceAll(RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'), ' ');
    final first = artist.split(RegExp(r'\s*(?:,|&|;|/|\bfeat\.?\b|\bft\.?\b|\bx\b)\s*',
            caseSensitive: false)).first;
    add(buildQuery(title, artist));
    add('$bare $artist');
    add('$bare $first');
    add(bare);
    return out;
  }

  /// "[song name] [artist name]" - a "(feat. ...)" part of the title is left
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
    return [if (t.isNotEmpty) t else title.trim(), if (a.isNotEmpty) a].join(' ');
  }

  /// Among the lrclib results, the synced lyrics of the one whose length is
  /// closest to [seconds] (at most [toleranceSeconds] off), or null.
  @visibleForTesting
  static String? pickSynced(List<dynamic> results, int seconds) {
    String? best;
    var bestDiff = toleranceSeconds + 1;
    for (final r in results) {
      if (r is! Map) continue;
      final synced = r['syncedLyrics'];
      final dur = r['duration'];
      if (synced is! String || synced.trim().isEmpty || dur is! num) continue;
      final diff = (dur.round() - seconds).abs();
      if (diff <= toleranceSeconds && diff < bestDiff) {
        best = synced;
        bestDiff = diff;
        if (diff == 0) break;
      }
    }
    return best;
  }

  HttpClient? _http;

  /// One lrclib search. A network error, a busy server (429) or a server
  /// error (5xx) is retried a few times so that a hiccup is not mistaken for
  /// "no lyrics exist"; any other answer is final.
  Future<List<dynamic>> _search(String query, int gen) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      if (gen != _gen) return const [];
      if (attempt > 0) {
        await Future<void>.delayed(Duration(seconds: attempt * 2));
        if (gen != _gen) return const [];
      }
      try {
        final client = _http ??= HttpClient()
          ..connectionTimeout = const Duration(seconds: 15)
          ..userAgent = 'RESONANCE (lyrics download)';
        final uri = Uri.https('lrclib.net', '/api/search', {'q': query});
        final req = await client.getUrl(uri).timeout(const Duration(seconds: 20));
        req.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final res = await req.close().timeout(const Duration(seconds: 20));
        if (res.statusCode == 429 || res.statusCode >= 500) {
          await res.drain<void>();
          continue;
        }
        if (res.statusCode != 200) {
          await res.drain<void>();
          return const [];
        }
        final body =
            await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 30));
        final data = jsonDecode(body);
        return data is List ? data : const [];
      } catch (e) {
        if (gen != _gen) return const []; // aborted on purpose
        dlog('lrclib search "$query" failed (try ${attempt + 1}): $e');
      }
    }
    return const [];
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    _notifyTimer?.cancel();
    _http?.close(force: true);
    super.dispose();
  }
}

class _Job {
  _Job(this.album, this.track, this.gen);
  final Album album;
  final Track track;
  final int gen;
}
