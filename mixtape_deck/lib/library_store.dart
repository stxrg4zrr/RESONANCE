import 'player_channel.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:audio_metadata_reader/audio_metadata_reader.dart' show readMetadata;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'importer.dart';
import 'm3u.dart';
import 'models.dart';
import 'text_fix.dart';
import 'theme.dart';

/// Shrinks a big artist picture before it goes into the backup file (runs in
/// a background isolate). Small pictures are kept exactly as they are.
List<int> _shrinkPicture(List<int> bytes) {
  try {
    final src = im.decodeImage(Uint8List.fromList(bytes));
    if (src == null) return bytes;
    final longest = src.width > src.height ? src.width : src.height;
    if (longest <= 1000 && bytes.length < 500 * 1024) return bytes;
    final scaled = longest > 1000
        ? (src.width >= src.height
            ? im.copyResize(src, width: 1000)
            : im.copyResize(src, height: 1000))
        : src;
    return im.encodeJpg(scaled, quality: 88);
  } catch (_) {
    return bytes;
  }
}

enum SortMode { titleAsc, titleDesc, artistAsc, newest }

enum VideoSort { titleAsc, titleDesc, newest }

/// All the tapes of one artist (the cover is the first tape's cover).
class ArtistGroup {
  ArtistGroup(this.key, this.name, this.albums, {this.pinnedAt, this.customCover});

  final String key;
  final String name;
  final List<Album> albums; // sorted by title
  final int? pinnedAt;

  /// Picture the user chose for this artist (null = use the first tape's).
  final String? customCover;

  bool get pinned => pinnedAt != null;
  Album get first => albums.first;
  String? get cover => customCover ?? first.coverPath;
  int get newest => albums.fold<int>(0, (m, a) => a.addedAt > m ? a.addedAt : m);
  int get trackCount => albums.fold<int>(0, (n, a) => n + a.tracks.length);
}

class ImportResult {
  const ImportResult(this.ok, this.failures,
      {this.duplicates = 0, this.warnings = const []});
  final int ok;
  final List<String> failures;

  /// Tapes that were already in the library (skipped, not added twice).
  final int duplicates;

  /// Tapes that were added, but some files inside could not be read.
  final List<String> warnings;
}

class LibraryStore extends ChangeNotifier {
  LibraryStore._(this._albumBox, this._playlistBox, this._prefs);

  final Box<String> _albumBox;
  final Box<String> _playlistBox;
  final Box<String> _prefs;

  List<Album> _albums = [];
  List<Playlist> _playlists = [];
  Map<String, TrackRef> _index = {};

  // Play counts come from the native player (it counts even with the screen off).
  static const MethodChannel _playerCh = PlayerChannel();
  Map<String, List<int>> _plays = {}; // track id -> [times played, last played (ms)]
  final Playlist _mostPlayed =
      Playlist(id: 'most_played', name: 'Most played', colorValue: 0xFFFF5500);

  String query = '';
  String videoQuery = ''; // the search box inside the Videos tab
  SortMode sort = SortMode.titleAsc;
  bool sortDesc = false; // "Ascending" / "Descending" in the sort menu
  int artistSortMode = 0; // Artists tab: 0 = by name, 1 = recently added, 2 = number of tapes
  bool get artistSortNewest => artistSortMode == 1;
  bool artistSortDesc = false;
  Map<String, int> _pinnedArtists = {}; // artist key -> when it was pinned
  Map<String, String> _artistCovers = {}; // artist key -> picture chosen by the user
  VideoSort videoSort = VideoSort.titleAsc; // titleAsc = by title, newest = recently added
  bool videoSortDesc = false; // "Ascending" / "Descending" in the videos sort menu
  bool importing = false;
  String? status;
  double? progress;
  int importDone = 0; // tapes finished in the current import
  int importTotal = 0; // tapes in the current import
  String? importName; // tape being imported right now (null = music files)

  static Future<LibraryStore> open() async {
    final a = await Hive.openBox<String>('albums');
    final pl = await Hive.openBox<String>('playlists');
    final pr = await Hive.openBox<String>('prefs');
    await _fixIosPaths([a, pl, pr]);
    final s = LibraryStore._(a, pl, pr);
    s._load();
    await s._ensureFavorites();
    await s._repairText();
    await s.reloadPlayCounts();
    return s;
  }

  // ---------------------------------------------------------------- loading

  void _load() {
    final albums = <Album>[];
    for (final v in _albumBox.values) {
      try {
        albums.add(Album.fromJson(Map<String, dynamic>.from(jsonDecode(v) as Map)));
      } catch (_) {}
    }
    _albums = albums;

    final lists = <Playlist>[];
    for (final v in _playlistBox.values) {
      try {
        lists.add(Playlist.fromJson(Map<String, dynamic>.from(jsonDecode(v) as Map)));
      } catch (_) {}
    }
    _playlists = lists;

    // New saves hold the color itself. The old index-based color setting is
    // ignored (those colors were removed; orange is the default).
    final ac = int.tryParse(_prefs.get('accentColor') ?? '');
    if (ac != null) Accent.set(Color(ac));

    final s = int.tryParse(_prefs.get('sort') ?? '');
    if (s != null && s >= 0 && s < SortMode.values.length) sort = SortMode.values[s];
    if (sort == SortMode.titleDesc) {
      // old setting "Title Z to A" = Album + Descending
      sort = SortMode.titleAsc;
      sortDesc = true;
    } else {
      sortDesc = _prefs.get('sortDesc') == '1';
    }
    artistSortMode = int.tryParse('${_prefs.get('artistMode') ?? ''}') ??
        (_prefs.get('artistNewest') == '1' ? 1 : 0);
    artistSortDesc = _prefs.get('artistDesc') == '1';
    videoSort = _prefs.get('videoNewest') == '1' ? VideoSort.newest : VideoSort.titleAsc;
    videoSortDesc = _prefs.get('videoDesc') == '1';
    try {
      final raw = _prefs.get('pinnedArtists');
      if (raw != null) {
        _pinnedArtists = (jsonDecode(raw) as Map)
            .map((k, v) => MapEntry(k as String, (v as num).toInt()));
      }
    } catch (_) {}
    try {
      final raw = _prefs.get('artistCovers');
      if (raw != null) {
        _artistCovers = (jsonDecode(raw) as Map)
            .map((k, v) => MapEntry(k as String, v as String));
      }
    } catch (_) {}

    _reindex();
    for (final pl in _playlists) {
      pl.trackIds.removeWhere((id) => !_index.containsKey(id));
    }
  }

  void _reindex() {
    _index = {
      for (final a in _albums)
        for (final t in a.tracks) t.id: TrackRef(t, a),
    };
  }

  /// Heals names that were imported with garbled tag text.
  Future<void> _repairText() async {
    for (final a in _albums) {
      var changed = false;
      final t = fixTagText(a.title);
      if (t.isNotEmpty && t != a.title) {
        a.title = t;
        changed = true;
      }
      final ar = fixTagText(a.artist);
      if (ar.isNotEmpty && ar != a.artist) {
        a.artist = ar;
        changed = true;
      }
      for (final tr in a.tracks) {
        final x = fixTagText(tr.title);
        if (x.isNotEmpty && x != tr.title) {
          tr.title = x;
          changed = true;
        }
      }
      if (changed) await _saveAlbum(a);
    }
  }

  Future<void> _ensureFavorites() async {
    if (_playlists.any((x) => x.isFavorites)) return;
    final fav = Playlist(id: 'favorites', name: 'Favorite Tracks', colorValue: 0xFFE8A33D);
    _playlists.add(fav);
    await _savePlaylist(fav);
  }

  // ------------------------------------------------------------------ albums

  int get count => _albums.where((a) => !a.hidden).length;
  int get trackCount => _index.length;
  int get visibleTrackCount => _albums
      .where((a) => !a.hidden)
      .fold<int>(0, (sum, a) => sum + a.tracks.length);
  int get artistCount => _albums.map((a) => a.artist.toLowerCase()).toSet().length;

  TrackRef? ref(String trackId) => _index[trackId];

  List<TrackRef> tracksOf(Album a) =>
      a.tracks.map((t) => TrackRef(t, a)).toList();

  /// Key used for sorting and for the alphabet scroller.
  String keyOf(Album a) => sort == SortMode.artistAsc ? a.artist : a.title;

  Iterable<Album> _filtered() {
    final q = query.trim().toLowerCase();
    final visible = _albums.where((a) => !a.hidden);
    if (q.isEmpty) return visible;
    return visible.where((a) =>
        a.title.toLowerCase().contains(q) || a.artist.toLowerCase().contains(q));
  }

  int _cmp(Album a, Album b) {
    final c = _cmpBase(a, b);
    return sortDesc ? -c : c;
  }

  int _cmpBase(Album a, Album b) {
    switch (sort) {
      case SortMode.titleAsc:
      case SortMode.titleDesc:
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      case SortMode.artistAsc:
        {
          final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
          return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        }
      case SortMode.newest:
        return b.addedAt.compareTo(a.addedAt);
    }
  }

  /// Every tape (including hidden ones), unfiltered. Used by the lyrics downloader.
  List<Album> get allAlbums => List.unmodifiable(_albums);

  Album? albumById(String id) {
    for (final a in _albums) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Small string settings for helper features (e.g. the lyrics download queue).
  String? getPref(String key) => _prefs.get(key);
  Future<void> putPref(String key, String value) => _prefs.put(key, value);
  Future<void> deletePref(String key) => _prefs.delete(key);

  List<Album> get albums => _filtered().toList()..sort(_cmp);
  /// Pinned tapes, in the order they were pinned (first pinned = first, left).
  /// Tapes pinned before this existed keep their old order, ahead of new pins.
  List<Album> get pinned => _filtered().where((a) => a.pinned).toList()
    ..sort((a, b) {
      final c = (a.pinnedAt ?? 0).compareTo(b.pinnedAt ?? 0);
      return c != 0 ? c : _cmp(a, b);
    });

  List<TrackRef> get allAudio {
    final all = <TrackRef>[];
    for (final a in _albums) {
      if (a.hidden) continue;
      for (final t in a.tracks) {
        if (!t.isVideo) all.add(TrackRef(t, a));
      }
    }
    if (all.isNotEmpty) return all;
    return [
      for (final a in _albums)
        for (final t in a.tracks) TrackRef(t, a),
    ];
  }

  List<TrackRef> get videos {
    final q = videoQuery.trim().toLowerCase();
    final out = <TrackRef>[];
    for (final a in _albums) {
      for (final t in a.tracks) {
        if (!t.isVideo) continue;
        if (q.isNotEmpty &&
            !t.title.toLowerCase().contains(q) &&
            !a.title.toLowerCase().contains(q) &&
            !a.artist.toLowerCase().contains(q)) {
          continue;
        }
        out.add(TrackRef(t, a));
      }
    }
    // same rules as the Tapes / Artists menu: a field + Ascending / Descending
    int cmp(TrackRef x, TrackRef y) {
      final c = videoSort == VideoSort.newest
          ? y.album.addedAt.compareTo(x.album.addedAt)
          : x.track.title.toLowerCase().compareTo(y.track.title.toLowerCase());
      return videoSortDesc ? -c : c;
    }

    out.sort(cmp);
    return out;
  }

  void setQuery(String q) {
    query = q;
    notifyListeners();
  }

  void setVideoQuery(String q) {
    videoQuery = q;
    notifyListeners();
  }

  /// App color: orange (default) or any color from the palettes.
  Future<void> setAccent(Color c) async {
    Accent.set(c);
    await _prefs.put('accentColor', c.toARGB32().toString());
    rebuildWholeApp();
  }

  Future<void> setVideoSort({bool? newest, bool? desc}) async {
    if (newest != null) videoSort = newest ? VideoSort.newest : VideoSort.titleAsc;
    if (desc != null) videoSortDesc = desc;
    await _prefs.put('videoNewest', videoSort == VideoSort.newest ? '1' : '0');
    await _prefs.put('videoDesc', videoSortDesc ? '1' : '0');
    notifyListeners();
  }

  Future<void> setSort(SortMode m) async {
    sort = m;
    await _prefs.put('sort', m.index.toString());
    notifyListeners();
  }

  Future<void> setSortDesc(bool v) async {
    sortDesc = v;
    await _prefs.put('sortDesc', v ? '1' : '0');
    notifyListeners();
  }

  // ----------------------------------------------------------------- lyrics
  //
  // Lyrics are saved per track ('lyr:<trackId>'). Track ids change when the app
  // is reinstalled, so a backup identifies a song by artist + tape + title.
  // A restored backup is kept as a "pool": any song that matches it shows its
  // lyrics, no matter if the tape was imported before or after the restore.

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _fullKey(String artist, String album, String title) =>
      '${_norm(artist)}|${_norm(album)}|${_norm(title)}';

  static String _looseKey(String artist, String title) =>
      '${_norm(artist)}||${_norm(title)}';

  // restored lyrics: full key -> entry, plus artist+title -> entry
  Map<String, Map<String, String>>? _poolFull;
  Map<String, Map<String, String>>? _poolLoose;

  void _loadPool() {
    if (_poolFull != null) return;
    final full = <String, Map<String, String>>{};
    final loose = <String, Map<String, String>>{};
    try {
      final raw = _prefs.get('lyricsPool');
      if (raw != null) {
        for (final e in jsonDecode(raw) as List) {
          final m = Map<String, String>.from((e as Map).map(
              (k, v) => MapEntry(k.toString(), v?.toString() ?? '')));
          final l = m['l'] ?? '';
          if (l.trim().isEmpty) continue;
          full[_fullKey(m['a'] ?? '', m['al'] ?? '', m['t'] ?? '')] = m;
          loose.putIfAbsent(_looseKey(m['a'] ?? '', m['t'] ?? ''), () => m);
        }
      }
    } catch (_) {}
    _poolFull = full;
    _poolLoose = loose;
  }

  Future<void> _savePool() async {
    final list = _poolFull!.values.toList();
    if (list.isEmpty) {
      await _prefs.delete('lyricsPool');
    } else {
      await _prefs.put('lyricsPool', jsonEncode(list));
    }
  }

  String? _poolLyrics(String trackId) {
    final r = _index[trackId];
    if (r == null) return null;
    _loadPool();
    if (_poolFull!.isEmpty) return null;
    final m = _poolFull![_fullKey(r.album.artist, r.album.title, r.track.title)] ??
        _poolLoose![_looseKey(r.album.artist, r.track.title)];
    return m?['l'];
  }

  String? lyricsOf(String trackId) {
    final own = _prefs.get('lyr:$trackId');
    if (own != null) return own.trim().isEmpty ? null : own; // '' = cleared by the user
    return _poolLyrics(trackId);
  }

  /// Tells the screens that something changed (used after batched changes).
  void refresh() => notifyListeners();

  Future<void> setLyrics(String trackId, String? text, {bool notify = true}) async {
    if (text == null || text.trim().isEmpty) {
      // '' (not delete): the user cleared them, so a restored backup must not bring them back
      await _prefs.put('lyr:$trackId', '');
    } else {
      await _prefs.put('lyr:$trackId', text);
    }
    if (notify) notifyListeners();
  }

  /// Every lyric the app has right now, plus the pictures the user chose for
  /// artists, as the text of a backup file (null when there is nothing to
  /// back up). Artists whose picture was never changed are not included.
  Future<String?> lyricsBackupJson() async {
    _loadPool();
    final out = <String, Map<String, String>>{..._poolFull!};
    var any = out.isNotEmpty;
    for (final r in _index.values) {
      final own = _prefs.get('lyr:${r.track.id}');
      if (own == null) continue;
      final key = _fullKey(r.album.artist, r.album.title, r.track.title);
      if (own.trim().isEmpty) {
        out.remove(key); // cleared by the user
        continue;
      }
      out[key] = {'a': r.album.artist, 'al': r.album.title, 't': r.track.title, 'l': own};
      any = true;
    }

    // pictures the user picked for artists
    final pics = <Map<String, String>>[];
    for (final e in _artistCovers.entries) {
      try {
        final f = File(e.value);
        if (!await f.exists()) continue;
        final bytes = await compute(_shrinkPicture, await f.readAsBytes());
        pics.add({'k': e.key, 'img': base64Encode(bytes)});
      } catch (_) {}
    }

    if ((out.isEmpty || !any) && pics.isEmpty) return null;
    return const JsonEncoder.withIndent(' ').convert({
      'app': 'RESONANCE',
      'type': 'lyrics-backup',
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'count': out.length,
      'items': out.values.toList(),
      'artistPictures': pics,
    });
  }

  /// Reads a backup file. Returns (songs in the file, songs that already
  /// match a track of the library right now, artist pictures restored).
  Future<(int, int, int)> restoreLyricsBackup(String json) async {
    final data = jsonDecode(json);
    if (data is! Map || data['type'] != 'lyrics-backup' || data['items'] is! List) {
      throw const FormatException('Not a RESONANCE lyrics backup');
    }
    _loadPool();
    var n = 0;
    for (final e in data['items'] as List) {
      if (e is! Map) continue;
      final m = Map<String, String>.from(
          e.map((k, v) => MapEntry(k.toString(), v?.toString() ?? '')));
      final l = m['l'] ?? '';
      if (l.trim().isEmpty) continue;
      _poolFull![_fullKey(m['a'] ?? '', m['al'] ?? '', m['t'] ?? '')] = {
        'a': m['a'] ?? '',
        'al': m['al'] ?? '',
        't': m['t'] ?? '',
        'l': l,
      };
      n++;
    }
    // rebuild the loose index and save
    _poolLoose = {};
    for (final m in _poolFull!.values) {
      _poolLoose!.putIfAbsent(_looseKey(m['a'] ?? '', m['t'] ?? ''), () => m);
    }
    await _savePool();
    // songs restored on purpose should show the restored text, so forget
    // lyrics a user "cleared" for tracks that the backup covers
    var matched = 0;
    for (final r in _index.values) {
      final k = _prefs.get('lyr:${r.track.id}');
      if (_poolLyrics(r.track.id) != null) {
        matched++;
        if (k != null && k.trim().isEmpty) await _prefs.delete('lyr:${r.track.id}');
      }
    }

    // artist pictures (kept by artist name, so they also show up for artists
    // whose tapes are imported later)
    var pics = 0;
    final rawPics = data['artistPictures'];
    if (rawPics is List) {
      final dir = await getApplicationSupportDirectory();
      final folder = Directory(p.join(dir.path, 'artist_covers'));
      await folder.create(recursive: true);
      for (final e in rawPics) {
        if (e is! Map) continue;
        final key = e['k']?.toString() ?? '';
        final b64 = e['img']?.toString() ?? '';
        if (key.isEmpty || b64.isEmpty) continue;
        try {
          final bytes = base64Decode(b64);
          final safe = key.replaceAll(RegExp(r'[^a-z0-9]'), '_');
          final dest = p.join(
              folder.path, '${safe}_${DateTime.now().millisecondsSinceEpoch}_$pics.jpg');
          await File(dest).writeAsBytes(bytes, flush: true);
          final old = _artistCovers[key];
          _artistCovers[key] = dest;
          if (old != null) {
            try {
              await File(old).delete();
            } catch (_) {}
          }
          pics++;
        } catch (_) {}
      }
      if (pics > 0) await _prefs.put('artistCovers', jsonEncode(_artistCovers));
    }

    notifyListeners();
    return (n, matched, pics);
  }

  // ----------------------------------------------------------------- artists

  static String artistKeyOf(Album a) {
    final t = a.artist.trim().toLowerCase();
    return t.isEmpty ? 'unknown artist' : t;
  }

  List<ArtistGroup> _group(Iterable<Album> src) {
    final map = <String, List<Album>>{};
    for (final a in src) {
      (map[artistKeyOf(a)] ??= []).add(a);
    }
    final out = <ArtistGroup>[];
    map.forEach((k, list) {
      list.sort((x, y) => x.title.toLowerCase().compareTo(y.title.toLowerCase()));
      final nm = list.first.artist.trim().isEmpty
          ? 'Unknown artist'
          : list.first.artist.trim();
      final cc = _artistCovers[k];
      out.add(ArtistGroup(k, nm, list,
          pinnedAt: _pinnedArtists[k],
          customCover: (cc != null && File(cc).existsSync()) ? cc : null));
    });
    return out;
  }

  int _artistCmp(ArtistGroup a, ArtistGroup b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    final c = switch (artistSortMode) {
      1 => b.newest.compareTo(a.newest),
      // most tapes first; artists with the same count stay in name order
      2 => b.albums.length != a.albums.length
          ? b.albums.length.compareTo(a.albums.length)
          : byName,
      _ => byName,
    };
    return artistSortDesc ? -c : c;
  }

  /// Artists that match the search box, sorted.
  List<ArtistGroup> get artists => _group(_filtered()).toList()..sort(_artistCmp);

  /// Pinned artists, in the order they were pinned.
  List<ArtistGroup> get pinnedArtists => _group(_filtered())
      .where((g) => g.pinned)
      .toList()
    ..sort((a, b) => (a.pinnedAt ?? 0).compareTo(b.pinnedAt ?? 0));

  /// One artist with ALL of its tapes (ignores the search box).
  ArtistGroup? artistByKey(String key) {
    final list = _albums.where((a) => !a.hidden && artistKeyOf(a) == key);
    if (list.isEmpty) return null;
    return _group(list).first;
  }

  Future<void> toggleArtistPin(String key) async {
    if (_pinnedArtists.containsKey(key)) {
      _pinnedArtists.remove(key);
    } else {
      _pinnedArtists[key] = DateTime.now().millisecondsSinceEpoch;
    }
    await _prefs.put('pinnedArtists', jsonEncode(_pinnedArtists));
    notifyListeners();
  }

  /// The user picks his own picture for an artist.
  Future<void> setArtistCover(String key, String srcPath) async {
    final dir = await getApplicationSupportDirectory();
    final folder = Directory(p.join(dir.path, 'artist_covers'));
    await folder.create(recursive: true);
    final ext = p.extension(srcPath).isEmpty ? '.jpg' : p.extension(srcPath);
    final safe = key.replaceAll(RegExp(r'[^a-z0-9]'), '_');
    final dest = p.join(
        folder.path, '${safe}_${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(srcPath).copy(dest);
    final old = _artistCovers[key];
    _artistCovers[key] = dest;
    if (old != null) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
    await _prefs.put('artistCovers', jsonEncode(_artistCovers));
    notifyListeners();
  }

  /// Back to the first tape's cover.
  Future<void> resetArtistCover(String key) async {
    final old = _artistCovers.remove(key);
    if (old != null) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
    await _prefs.put('artistCovers', jsonEncode(_artistCovers));
    notifyListeners();
  }

  Future<void> setArtistSort({int? mode, bool? desc}) async {
    if (mode != null) artistSortMode = mode;
    if (desc != null) artistSortDesc = desc;
    await _prefs.put('artistMode', '$artistSortMode');
    await _prefs.put('artistDesc', artistSortDesc ? '1' : '0');
    notifyListeners();
  }

  /// Every audio track of an artist, tape by tape.
  List<TrackRef> tracksOfArtist(ArtistGroup g) => [
        for (final a in g.albums)
          for (final t in a.tracks)
            if (!t.isVideo) TrackRef(t, a),
      ];

  Future<void> _saveAlbum(Album a) => _albumBox.put(a.id, jsonEncode(a.toJson()));

  Future<void> togglePin(Album a) async {
    a.pinned = !a.pinned;
    a.pinnedAt = a.pinned ? DateTime.now().millisecondsSinceEpoch : null;
    await _saveAlbum(a);
    notifyListeners();
  }

  Future<void> updateAlbum(
    Album a, {
    required String title,
    required String artist,
    Map<String, String> trackTitles = const {},
  }) async {
    if (title.trim().isNotEmpty) a.title = title.trim();
    if (artist.trim().isNotEmpty) a.artist = artist.trim();
    for (final t in a.tracks) {
      final nt = trackTitles[t.id];
      if (nt != null && nt.trim().isNotEmpty) t.title = nt.trim();
    }
    await _saveAlbum(a);
    notifyListeners();
  }

  Future<void> setAlbumCover(Album a, String srcPath) async {
    final ext = p.extension(srcPath).isEmpty ? '.jpg' : p.extension(srcPath);
    final dest = p.join(a.dirPath, 'cover_custom_${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(srcPath).copy(dest);
    final old = a.coverPath;
    a.coverPath = dest;
    if (old != null && p.basename(old).startsWith('cover_custom_')) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
    await _saveAlbum(a);
    notifyListeners();
  }

  Future<void> deleteAlbum(Album a) async {
    final ids = a.tracks.map((t) => t.id).toSet();
    _albums.removeWhere((x) => x.id == a.id);
    _reindex();
    await _albumBox.delete(a.id);
    for (final pl in _playlists) {
      final before = pl.trackIds.length;
      pl.trackIds.removeWhere(ids.contains);
      if (pl.trackIds.length != before) await _savePlaylist(pl);
    }
    try {
      await Directory(a.dirPath).delete(recursive: true);
    } catch (_) {}
    notifyListeners();
  }

  /// Removes one video (file + library entry). If it was the last track of its
  /// tape/album, the whole entry goes.
  Future<void> deleteVideo(TrackRef r) async {
    final a = r.album;
    final t = r.track;
    a.tracks.removeWhere((x) => x.id == t.id);
    try {
      await File(t.path).delete();
    } catch (_) {}
    for (final pl in _playlists) {
      if (pl.trackIds.remove(t.id)) await _savePlaylist(pl);
    }
    if (a.tracks.isEmpty) {
      await deleteAlbum(a);
    } else {
      _reindex();
      await _saveAlbum(a);
      notifyListeners();
    }
  }

  /// Renames one track / video (only inside the app; the file is untouched).
  Future<void> renameTrack(Track t, String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return;
    t.title = clean;
    final a = _index[t.id]?.album;
    if (a != null) await _saveAlbum(a);
    notifyListeners();
  }

  Future<void> _audioChain = Future<void>.value();

  /// Reads an audio track's length once (for the track lists) and keeps it in
  /// memory. One at a time, so the list stays smooth.
  Future<void> ensureAudioDuration(Track t) {
    if (t.durationMs != null || t.isVideo) return Future<void>.value();
    final done = Completer<void>();
    _audioChain = _audioChain.then((_) async {
      if (t.durationMs == null) {
        var ms = 0;
        try {
          final dynamic md = readMetadata(File(t.path), getImage: false);
          final d = md.duration;
          if (d is Duration) ms = d.inMilliseconds;
        } catch (_) {}
        t.durationMs = ms;
      }
      await Future<void>.delayed(Duration.zero);
      done.complete();
    });
    return done.future;
  }

  Future<void> _durChain = Future<void>.value();

  /// Reads a video's length once (for the Videos tab) and remembers it.
  Future<void> ensureVideoDuration(Track t) {
    if (t.durationMs != null) return Future<void>.value();
    final done = Completer<void>();
    _durChain = _durChain.then((_) async {
      if (t.durationMs == null) {
        VideoPlayerController? vc;
        try {
          vc = VideoPlayerController.file(File(t.path));
          await vc.initialize();
          t.durationMs = vc.value.duration.inMilliseconds;
        } catch (_) {
          t.durationMs = 0;
        } finally {
          try {
            await vc?.dispose();
          } catch (_) {}
        }
        final a = _index[t.id]?.album;
        if (a != null) await _saveAlbum(a);
        notifyListeners();
      }
      done.complete();
    });
    return done.future;
  }

  // ---------------------------------------------------------------- playlists

  Playlist get favorites => _playlists.firstWhere((x) => x.isFavorites);

  List<Playlist> get playlists {
    final q = query.trim().toLowerCase();
    // Favorites first, "Most played" right under it, then the rest by name.
    final l = [..._playlists, _mostPlayed]
        .where((x) => q.isEmpty || x.name.toLowerCase().contains(q))
        .toList();
    int rank(Playlist x) => x.isFavorites ? 0 : (x.isMostPlayed ? 1 : 2);
    l.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return l;
  }

  // ---------------------------------------------------------------- M3U files
  //
  // Track ids and file locations change when the app is reinstalled, so a
  // playlist file is matched by artist / tape / title / file name.

  /// The playlists the user owns (not the automatic "Most played").
  List<Playlist> get savedPlaylists => List.unmodifiable(_playlists);

  String playlistM3u(Playlist x) {
    String part(String s) => s.replaceAll(RegExp(r'[\\/]'), '_');
    return writeM3u(x.name, x.colorValue, [
      for (final r in playlistTracks(x))
        M3uEntry(
          path: '${part(r.album.artist)}/${part(r.album.title)}/${p.basename(r.track.path)}',
          artist: r.album.artist,
          album: r.album.title,
          title: r.track.title,
          seconds: r.track.durationMs == null || r.track.durationMs == 0
              ? -1
              : (r.track.durationMs! / 1000).round(),
        ),
    ]);
  }

  /// The library track an M3U line means, or null. Strictest rule first.
  String? _matchEntry(M3uEntry e) {
    String? only(bool Function(TrackRef r) test) {
      for (final r in _index.values) {
        if (test(r)) return r.track.id;
      }
      return null;
    }

    bool sameArtist(TrackRef r) => _norm(r.album.artist) == _norm(e.artist);
    bool sameTitle(TrackRef r) => _norm(r.track.title) == _norm(e.title);
    final file = pathTail(e.path, 1);
    final folderFile = pathTail(e.path, 2);

    return only((r) =>
            sameArtist(r) && sameTitle(r) && _norm(r.album.title) == _norm(e.album)) ??
        only((r) => sameArtist(r) && pathTail(r.track.path, 1) == file) ??
        only((r) => sameArtist(r) && sameTitle(r)) ??
        only((r) => pathTail(r.track.path, 2) == folderFile) ??
        // no artist in the file: accept a title or file name only if unambiguous
        (e.artist.isEmpty ? _unique(e, file) : null);
  }

  String? _unique(M3uEntry e, String file) {
    for (final test in <bool Function(TrackRef)>[
      (r) => pathTail(r.track.path, 1) == file,
      (r) => e.info.isNotEmpty && _norm(r.track.title) == _norm(e.info),
    ]) {
      final hits = _index.values.where(test).take(2).toList();
      if (hits.length == 1) return hits.first.track.id;
    }
    return null;
  }

  /// Adds one parsed playlist. A playlist with the same name is completed
  /// instead of duplicated, so importing a backup again is safe.
  Future<({bool imported, int found, int missing})> importM3u(
      M3uList m, String fallbackName) async {
    final ids = <String>[];
    var missing = 0;
    for (final e in m.entries) {
      final id = _matchEntry(e);
      if (id == null) {
        missing++;
      } else if (!ids.contains(id)) {
        ids.add(id);
      }
    }
    // nothing matched (or not a playlist at all): do not leave an empty one
    if (ids.isEmpty && (m.entries.isNotEmpty || m.name == null)) {
      return (imported: false, found: 0, missing: missing);
    }

    var name = (m.name ?? fallbackName).trim();
    if (name.isEmpty) name = 'Imported playlist';
    if (_norm(name) == _norm(_mostPlayed.name)) name = '$name (imported)';

    Playlist? x;
    for (final pl in _playlists) {
      if (_norm(pl.name) == _norm(name)) {
        x = pl;
        break;
      }
    }
    x ??= await createPlaylist(name, m.colorValue ?? 0xFF1890FF);

    // Songs that were missing last time go back to their place, unless the
    // user has since added songs that the file does not know.
    if (x.trackIds.every(ids.contains)) {
      x.trackIds
        ..clear()
        ..addAll(ids);
    } else {
      x.trackIds.addAll(ids.where((id) => !x!.trackIds.contains(id)).toList());
    }
    await _savePlaylist(x);
    notifyListeners();
    return (imported: true, found: ids.length, missing: missing);
  }

  // ------------------------------------------------------------- play counts

  /// How many times a song was played (0 = never).
  int playCount(String trackId) => _plays[trackId]?[0] ?? 0;

  /// Asks the native player for the counts and rebuilds "Most played"
  /// (the 100 most played songs, most played first).
  Future<void> reloadPlayCounts() async {
    try {
      final raw = await _playerCh.invokeMethod<String>('getPlayCounts');
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw) as Map;
      final plays = <String, List<int>>{};
      m.forEach((k, v) {
        if (v is List && v.isNotEmpty) {
          plays[k as String] = [
            (v[0] as num).toInt(),
            v.length > 1 ? (v[1] as num).toInt() : 0,
          ];
        }
      });
      _plays = plays;
    } catch (_) {
      return;
    }
    final top = _plays.entries
        .where((e) => e.value[0] > 0 && _index.containsKey(e.key))
        .toList()
      ..sort((a, b) {
        // most plays first; same number of plays -> A to Z by song title
        final c = b.value[0].compareTo(a.value[0]);
        if (c != 0) return c;
        final ta = _index[a.key]!.track.title.toLowerCase();
        final tb = _index[b.key]!.track.title.toLowerCase();
        final t = ta.compareTo(tb);
        return t != 0 ? t : a.key.compareTo(b.key);
      });
    final ids = top.take(100).map((e) => e.key).toList();
    _mostPlayed.trackIds
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  // ------------------------------------------------------ music file import

  /// "file name|size" of every loose music file that is already in a tape.
  Set<String> _knownSources() {
    final out = <String>{};
    for (final a in _albums) {
      final src = a.source;
      if (src == null || !src.startsWith('audio\n')) continue;
      out.addAll(src.split('\n').skip(1));
    }
    return out;
  }

  /// A tape made from music files earlier, with the same album + artist.
  Album? _findAudioTape(String title, String artist) {
    for (final a in _albums) {
      if (a.hidden || !(a.source?.startsWith('audio\n') ?? false)) continue;
      if (a.title.toLowerCase() == title.toLowerCase() &&
          a.artist.toLowerCase() == artist.toLowerCase()) {
        return a;
      }
    }
    return null;
  }

  List<TrackRef> playlistTracks(Playlist x) =>
      x.trackIds.map((id) => _index[id]).whereType<TrackRef>().toList();

  int get playlistTrackTotal {
    final ids = <String>{};
    for (final x in _playlists) {
      ids.addAll(x.trackIds);
    }
    return ids.length;
  }

  int get playlistArtistTotal {
    final artists = <String>{};
    for (final x in _playlists) {
      for (final id in x.trackIds) {
        final r = _index[id];
        if (r != null) artists.add(r.album.artist.toLowerCase());
      }
    }
    return artists.length;
  }

  Future<void> _savePlaylist(Playlist x) =>
      _playlistBox.put(x.id, jsonEncode(x.toJson()));

  Future<Playlist> createPlaylist(String name, int colorValue) async {
    final x = Playlist(
      id: 'pl_${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'New playlist' : name.trim(),
      colorValue: colorValue,
    );
    _playlists.add(x);
    await _savePlaylist(x);
    notifyListeners();
    return x;
  }

  Future<void> updatePlaylist(Playlist x, {String? name, int? colorValue}) async {
    if (x.isMostPlayed) return;
    if (name != null && name.trim().isNotEmpty && !x.isFavorites) x.name = name.trim();
    if (colorValue != null) x.colorValue = colorValue;
    await _savePlaylist(x);
    notifyListeners();
  }

  Future<void> setPlaylistCover(Playlist x, String srcPath) async {
    if (x.isFavorites || x.isMostPlayed) return; // these covers are fixed
    final dir = await getApplicationSupportDirectory();
    final d = Directory(p.join(dir.path, 'playlist_covers'));
    await d.create(recursive: true);
    final ext = p.extension(srcPath).isEmpty ? '.jpg' : p.extension(srcPath);
    final dest = p.join(d.path, '${x.id}_${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(srcPath).copy(dest);
    final old = x.coverPath;
    x.coverPath = dest;
    if (old != null) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
    await _savePlaylist(x);
    notifyListeners();
  }

  Future<void> deletePlaylist(Playlist x) async {
    if (x.isFavorites || x.isMostPlayed) return;
    _playlists.removeWhere((y) => y.id == x.id);
    await _playlistBox.delete(x.id);
    if (x.coverPath != null) {
      try {
        await File(x.coverPath!).delete();
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<int> addToPlaylist(Playlist x, List<String> ids) async {
    if (x.isMostPlayed) return 0;
    var added = 0;
    for (final id in ids) {
      if (!x.trackIds.contains(id) && _index.containsKey(id)) {
        x.trackIds.add(id);
        added++;
      }
    }
    if (added > 0) {
      await _savePlaylist(x);
      notifyListeners();
    }
    return added;
  }

  Future<void> removeFromPlaylist(Playlist x, String id) async {
    x.trackIds.remove(id);
    await _savePlaylist(x);
    notifyListeners();
  }

  /// Removes several songs from a playlist with a single save.
  Future<void> removeManyFromPlaylist(Playlist x, Iterable<String> ids) async {
    final set = ids.toSet();
    x.trackIds.removeWhere(set.contains);
    await _savePlaylist(x);
    notifyListeners();
  }

  Future<void> reorderPlaylist(Playlist x, int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= x.trackIds.length) return;
    final id = x.trackIds.removeAt(oldIndex);
    x.trackIds.insert(newIndex.clamp(0, x.trackIds.length).toInt(), id);
    await _savePlaylist(x);
    notifyListeners();
  }

  bool isFavorite(String trackId) => favorites.trackIds.contains(trackId);

  Future<void> toggleFavorite(String trackId) async {
    final f = favorites;
    if (f.trackIds.contains(trackId)) {
      f.trackIds.remove(trackId);
    } else if (_index.containsKey(trackId)) {
      f.trackIds.add(trackId);
    }
    await _savePlaylist(f);
    notifyListeners();
  }

  // ------------------------------------------------------------------ import

  void _deleteCached(String path) {
    try {
      if (path.contains('/cache/')) File(path).deleteSync();
    } catch (_) {}
  }

  CancelToken? _cancel;

  /// "Skip" button: gives up on the tape that is being imported right now.
  void skipCurrent() => _cancel?.cancel();

  /// Each entry is zipPath -> display name. One bad zip never stops the rest:
  /// a tape that fails or gets stuck is skipped (reported at the end) and the
  /// next one starts.
  Future<ImportResult> importZips(List<MapEntry<String, String>> picked) async {
    // Loose music files (mp3, m4a, flac ...) are handled together at the end:
    // each album tag becomes one tape.
    final audio = picked.where((f) => isAudioFileName(f.value)).toList();
    final zips = picked.where((f) => !isAudioFileName(f.value)).toList();
    importing = true;
    progress = 0;
    importDone = 0;
    importTotal = zips.length + audio.length;
    importName = null;
    notifyListeners();
    try {
      await WakelockPlus.enable(); // keep the screen on during big batches
    } catch (_) {}
    var ok = 0;
    var dups = 0;
    final failures = <String>[];
    final warnings = <String>[];
    var storageFull = false;
    var i = 0;

    try {
      for (; i < zips.length; i++) {
        final z = zips[i];
        status = 'Eating ${i + 1} of ${zips.length}\n${z.value}';
        progress = importTotal == 0 ? 0 : i / importTotal;
        importDone = i;
        importName = z.value.replaceFirst(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '');
        notifyListeners();
        final token = CancelToken();
        _cancel = token;
        try {
          int size = 0;
          try {
            size = File(z.key).lengthSync();
          } catch (_) {}
          final source = '${z.value}|$size';
          if (size > 0 && _albums.any((a) => a.source == source)) {
            dups++;
            continue;
          }

          final Album a;
          if (isVideoFileName(z.value)) {
            a = await Importer.importVideo(z.key, z.value);
          } else {
            // .zip, or anything that is really a zip with an odd name
            a = await Importer.importZip(z.key, z.value,
                cancel: token, notes: warnings);
          }
          a.source = source;
          _albums.add(a);
          _reindex();
          await _saveAlbum(a);
          ok++;
          notifyListeners();
        } on ImportException catch (e) {
          failures.add('${z.value}: ${e.message}');
          if (e.noSpace) {
            storageFull = true;
            _deleteCached(z.key);
            i++;
            break;
          }
        } catch (e) {
          final msg = e.toString().replaceFirst('Exception: ', '');
          failures.add('${z.value}: $msg');
        } finally {
          _cancel = null;
          _deleteCached(z.key);
          importDone = i + 1;
          progress = importTotal == 0 ? 0 : importDone / importTotal;
          notifyListeners();
        }
      }

      if (audio.isNotEmpty && !storageFull) {
        status = 'Reading ${audio.length} music file${audio.length == 1 ? '' : 's'}';
        importName = null;
        importDone = zips.length;
        progress = importTotal == 0 ? 0 : zips.length / importTotal;
        notifyListeners();
        final token = CancelToken();
        _cancel = token;
        try {
          final r = await Importer.importAudioFiles(
            audio,
            knownSources: _knownSources(),
            findExisting: _findAudioTape,
            cancel: token,
            onProgress: (done, total) {
              status = 'Reading music file ${done < total ? done + 1 : total} of $total';
              importDone = zips.length + done;
              progress = importTotal == 0 ? 0 : importDone / importTotal;
              notifyListeners();
            },
          );
          _albums.addAll(r.added);
          _reindex();
          for (final a in [...r.added, ...r.changed]) {
            await _saveAlbum(a);
          }
          ok += r.added.length + r.changed.length;
          dups += r.duplicates;
          failures.addAll(r.failures);
          notifyListeners();
        } catch (e) {
          failures.add('Music files: ${e.toString().replaceFirst('Exception: ', '')}');
        } finally {
          _cancel = null;
        }
      }
    } finally {
      for (final f in audio) {
        _deleteCached(f.key); // copies the picker made (moved ones are already gone)
      }
      // Tapes we never reached (storage full): free their cached copies.
      for (var k = i; k < zips.length; k++) {
        _deleteCached(zips[k].key);
      }
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      _cancel = null;
      importing = false;
      status = null;
      progress = null;
      importDone = 0;
      importTotal = 0;
      importName = null;
      notifyListeners();
    }
    if (storageFull && i < zips.length) {
      failures.add('${zips.length - i} more tape(s) were not tried because '
          'the phone storage is full.');
    }
    return ImportResult(ok, failures, duplicates: dups, warnings: warnings);
  }
}
  /// iPhone moves the app's folder when the app is updated or re-installed,
  /// so saved file paths are pointed at the current one.
  Future<void> _fixIosPaths(List<Box<String>> boxes) async {
    if (!Platform.isIOS) return;
    final dir = (await getApplicationSupportDirectory()).path;
    final folder = RegExp(r'/Containers/Data/Application/[0-9A-Fa-f-]{36}');
    final now = folder.firstMatch(dir)?.group(0);
    if (now == null) return;
    for (final box in boxes) {
      for (final key in box.keys.toList()) {
        final old = box.get(key)!;
        final fixed = old.replaceAll(folder, now);
        if (fixed != old) await box.put(key, fixed);
      }
    }
  }

