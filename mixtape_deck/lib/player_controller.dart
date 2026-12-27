import 'package:hive/hive.dart';
import 'player_channel.dart';
import 'dart:async' show StreamController, Timer, unawaited;
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show HapticFeedback, MethodCall, MethodChannel;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'app_keys.dart';
import 'debug_log.dart'; // dlog(): on-device log (Settings -> Playback log)
import 'library_store.dart';
import 'models.dart';
import 'utils.dart';

enum LoopMode { off, all, one }

/// Remote control for the native player.
///
/// Same design as Tape Eater: the ExoPlayer and the MediaSession live in the
/// native PlaybackService (android/.../PlaybackService.kt). The media card,
/// lock screen, notification and Bluetooth buttons talk to that player
/// directly. This class only SENDS commands over a MethodChannel and SHOWS the
/// state the service reports, so a press on the media card never depends on
/// Dart being awake.
class PlayerController extends ChangeNotifier {
  PlayerController(this.store) {
    _ch.setMethodCallHandler(_onNative);
    unawaited(_sync('startup'));
  }

  final LibraryStore store;
  static const MethodChannel _ch = PlayerChannel();

  List<TrackRef> queue = [];
  int index = -1;
  bool playing = false; // what the buttons show (follows the native player)
  bool shuffle = false; // UI flag: the queue was shuffled by us (see shuffleQueue)
  List<TrackRef>? _originalQueue; // order before the first shuffle
  LoopMode loop = LoopMode.off;
  Duration? duration;

  String _state = 'idle';
  bool _ended = false;
  Duration _position = Duration.zero;

  // The service reports the position 4 times a second. Between two reports the
  // position is worked out from this clock, so lyrics / bars move on every
  // frame (60 fps) instead of in 250 ms steps.
  final Stopwatch _clock = Stopwatch()..start();
  int _posStamp = 0;

  /// Position of the song right now, smooth (extrapolated between reports).
  Duration get livePosition {
    if (!playing || _state != 'ready') return _position;
    var ms = _position.inMilliseconds +
        (_clock.elapsedMilliseconds - _posStamp).clamp(0, 600).toInt();
    final d = duration;
    if (d != null && ms > d.inMilliseconds) ms = d.inMilliseconds;
    return Duration(milliseconds: ms);
  }

  /// A listener for the (slow) position reports, to also follow seeks while paused.
  Stream<Duration> get reportedPosition => _posCtl.stream;
  DateTime _localEditAt = DateTime.fromMillisecondsSinceEpoch(0);

  TrackRef? get current =>
      (index >= 0 && index < queue.length) ? queue[index] : null;

  bool get hasNext => index >= 0 && (index < queue.length - 1 || loop == LoopMode.all);

  final StreamController<Duration> _posCtl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durCtl =
      StreamController<Duration?>.broadcast();

  Stream<Duration> get positionStream async* {
    yield _position;
    yield* _posCtl.stream;
  }

  Stream<Duration?> get durationStream async* {
    yield duration;
    yield* _durCtl.stream;
  }

  /// One-line snapshot for the background heartbeat in the log.
  String describe() => 'playing=$playing state=$_state idx=$index/${queue.length} '
      'pos=${fmtDuration(_position)}';

  // ---------------------------------------------------------------------------
  // Native -> Dart
  // ---------------------------------------------------------------------------

  Future<dynamic> _onNative(MethodCall call) async {
    try {
      switch (call.method) {
        case 'log':
          dlog('N ${call.arguments}');
          break;
        case 'pos':
          final m = call.arguments as Map;
          _setPosition((m['p'] as num).toInt(), (m['d'] as num).toInt());
          break;
        case 'state':
          _applyState(Map<String, dynamic>.from(call.arguments as Map));
          break;
        case 'plays':
          // A play count changed (native side counts): refresh "Most played".
          unawaited(store.reloadPlayCounts());
          break;
      }
    } catch (e, st) {
      dlog('controller: native call ${call.method} ERROR: $e\n$st');
    }
    return null;
  }

  void _setPosition(int posMs, int durMs) {
    _position = Duration(milliseconds: max(0, posMs));
    _posStamp = _clock.elapsedMilliseconds;
    final d = durMs > 0 ? Duration(milliseconds: durMs) : null;
    if (d != duration) {
      duration = d;
      _durCtl.add(d);
    }
    _posCtl.add(_position);
  }

  String _lastStateLine = '';

  void _applyState(Map<String, dynamic> m) {
    final count = (m['count'] as num).toInt();
    final idx = (m['index'] as num).toInt();
    final act = m['playing'] as bool;
    final st = m['state'] as String;
    final sh = m['shuffle'] as bool;
    final rep = (m['repeat'] as num).toInt();
    final lp = rep == 1 ? LoopMode.one : (rep == 2 ? LoopMode.all : LoopMode.off);

    final line = 'playing=$act state=$st idx=$idx/$count shuffle=$sh repeat=$rep';
    if (line != _lastStateLine) {
      _lastStateLine = line;
      dlog('controller: native state $line');
    }

    var changed = false;
    // While a shuffle is on its way, native positions are out of date and would
    // show another song (and its lyrics) for a moment.
    if (index != idx &&
        _reorders == 0 &&
        DateTime.now().difference(_reorderedAt).inMilliseconds > 600) {
      if (scrub.value != null) _cancelScrub(); // track changed while holding
      index = idx;
      changed = true;
    }
    if (playing != act) {
      playing = act;
      changed = true;
    }
    // `shuffle` is owned by Dart now: the queue itself is reordered, the
    // native shuffle mode stays off, so the Queue sheet shows the real order.
    if (sh) unawaited(_call('setShuffle', {'on': false}));
    if (loop != lp) {
      loop = lp;
      changed = true;
    }
    final ended = st == 'ended';
    if (_state != st || _ended != ended) {
      _state = st;
      _ended = ended;
    }
    _setPosition((m['p'] as num).toInt(), (m['d'] as num).toInt());

    // The service still has songs but this screen lost its list (the app UI
    // was closed and reopened while the service kept playing): rebuild it.
    if (queue.isEmpty && count > 0) {
      unawaited(_sync('queue empty, native has $count'));
    } else if (queue.isNotEmpty &&
        count == 0 &&
        DateTime.now().difference(_localEditAt).inMilliseconds > 2500) {
      // The service lost its queue (it was stopped / killed).
      queue = [];
      index = -1;
      playing = false;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Asks the service what it holds and rebuilds the local list from it.
  Future<void> _sync(String why) async {
    try {
      final m = await _ch
          .invokeMapMethod<String, dynamic>('getState')
          .timeout(const Duration(seconds: 10));
      if (m == null) return;
      final ids = (m['ids'] as List?)?.cast<String>() ?? const <String>[];
      dlog('controller: sync ($why) native has ${ids.length} items');
      if (ids.isNotEmpty && queue.isEmpty) {
        final refs = <TrackRef>[];
        for (final id in ids) {
          final r = store.ref(id);
          if (r != null) refs.add(r);
        }
        if (refs.length == ids.length) {
          queue = refs;
        } else {
          dlog('controller: sync: ${ids.length - refs.length} songs are no longer '
              'in the library, list not restored');
        }
      }
      _applyState(m);
      notifyListeners();
    } catch (e) {
      dlog('controller: sync ($why) FAILED: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Covers for the notification / media card
  // ---------------------------------------------------------------------------

  // Small copies of the covers: the notification and the media card load them
  // on their own, and a huge cover makes that slow.
  final Map<String, String> _thumbs = {};

  Future<void> _prepareCovers(Iterable<TrackRef> items) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final seen = <String>{};
      for (final r in items) {
        final a = r.album;
        if (!seen.add(a.id) || _thumbs.containsKey(a.id)) continue;
        final cp = a.coverPath;
        if (cp == null) continue;
        try {
          final src = File(cp);
          if (!src.existsSync()) continue;
          final out = File(p.join(
              dir.path, 'notif_art', '${a.id}_${src.lengthSync()}.png'));
          if (!out.existsSync()) {
            final bytes = await src.readAsBytes();
            final codec = await ui
                .instantiateImageCodec(bytes, targetWidth: 512)
                .timeout(const Duration(seconds: 6));
            final frame = await codec.getNextFrame();
            final bd =
                await frame.image.toByteData(format: ui.ImageByteFormat.png);
            if (bd == null) continue;
            await out.parent.create(recursive: true);
            await out.writeAsBytes(bd.buffer.asUint8List());
          }
          _thumbs[a.id] = out.path;
        } catch (_) {}
      }
    } catch (_) {}
  }

  Map<String, Object?> _item(TrackRef r) {
    final cp = r.album.coverPath;
    final cover = _thumbs[r.album.id] ??
        ((cp != null && File(cp).existsSync()) ? cp : defaultCoverPath);
    return <String, Object?>{
      'id': r.track.id,
      'uri': Uri.file(r.track.path).toString(),
      'title': r.track.title,
      'artist': r.album.artist,
      'album': r.album.title,
      'art': cover.isEmpty ? null : Uri.file(cover).toString(),
    };
  }

  Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _ch.invokeMethod<void>(method, args);
    } catch (e, st) {
      dlog('controller: $method FAILED: $e\n$st');
    }
  }

  // ---------------------------------------------------------------------------
  // Notification permission (Android 13+ hides the media card without it)
  // ---------------------------------------------------------------------------

  bool _warnedNotif = false;

  Future<void> _checkNotifications() async {
    if (!Platform.isAndroid) return;
    try {
      var st = await Permission.notification.status;
      if (!st.isGranted) st = await Permission.notification.request();
      if (!st.isGranted && !_warnedNotif) {
        _warnedNotif = true;
        messengerKey.currentState?.showSnackBar(SnackBar(
          content: const Text(
              'Allow notifications to see the player on the lock screen'),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(label: 'SETTINGS', onPressed: openAppSettings),
        ));
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Commands
  // ---------------------------------------------------------------------------

  Future<void> playQueue(List<TrackRef> items, int start,
      {bool shuffleOn = false}) async {
    if (items.isEmpty) return;
    unawaited(_checkNotifications());
    _fastShuffleToken++; // a running background shuffle must stop adding songs
    await _prepareCovers(items);
    var list = List.of(items);
    var first = clampInt(start, 0, items.length - 1);
    if (shuffleOn) {
      // Real shuffle: the queue is stored in the shuffled order.
      _originalQueue = List.of(items);
      list.shuffle(Random());
      first = 0;
    } else {
      _originalQueue = null;
    }
    shuffle = shuffleOn;
    queue = list;
    index = first;
    playing = true;
    _localEditAt = DateTime.now();
    dlog('controller: playQueue(${list.length} tracks, start=$index, '
        'shuffle=$shuffleOn)');
    notifyListeners();
    await _call('setQueue', {
      'items': list.map(_item).toList(),
      'start': index,
      'shuffle': false,
    });
  }

  int _fastShuffleToken = 0;

  /// "Swipe to Shuffle": ONE random song starts right now (only its own cover is
  /// prepared), the rest of the library is shuffled and added in the
  /// background, a few songs first and then big chunks. Nothing waits for the
  /// covers of the whole library any more.
  Future<void> shuffleAllFast(List<TrackRef> all) async {
    if (all.isEmpty) return;
    final rnd = Random();
    final k = rnd.nextInt(all.length);
    final first = all[k];
    final rest = List.of(all)..removeAt(k);
    rest.shuffle(rnd);

    final token = ++_fastShuffleToken;
    await playQueue([first], 0); // starts at once
    shuffle = true;
    _originalQueue = List.of(all);
    notifyListeners();
    if (rest.isEmpty) return;

    unawaited(() async {
      var at = 0;
      var size = 12; // the first batch is tiny so "next" works immediately
      while (at < rest.length) {
        // the user started something else: stop adding
        if (token != _fastShuffleToken || queue.isEmpty || !identical(queue.first, first)) return;
        final chunk = rest.sublist(at, min(rest.length, at + size));
        at += chunk.length;
        size = 300;
        await _prepareCovers(chunk);
        if (token != _fastShuffleToken) return;
        queue.addAll(chunk);
        _localEditAt = DateTime.now();
        await _call('addItems', {'items': chunk.map(_item).toList(), 'at': -1});
        notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }());
  }

  Future<void> playAlbum(Album a, int start) =>
      playQueue(a.tracks.map((t) => TrackRef(t, a)).toList(), start);

  /// Puts tracks right after the one that is playing.
  Future<void> playNextMany(List<TrackRef> items) async {
    if (items.isEmpty) return;
    if (queue.isEmpty) {
      await playQueue(items, 0);
      return;
    }
    await _prepareCovers(items);
    final at = min(queue.length, max(0, index + 1));
    queue.insertAll(at, items);
    _originalQueue?.addAll(items);
    _localEditAt = DateTime.now();
    await _call('addItems', {'items': items.map(_item).toList(), 'at': at});
    await _resumeIfFinished(at);
    notifyListeners();
  }

  /// Adds tracks to the end of the queue.
  Future<void> addManyToQueue(List<TrackRef> items) async {
    if (items.isEmpty) return;
    if (queue.isEmpty) {
      await playQueue(items, 0);
      return;
    }
    await _prepareCovers(items);
    final first = queue.length;
    queue.addAll(items);
    _originalQueue?.addAll(items);
    _localEditAt = DateTime.now();
    await _call('addItems', {'items': items.map(_item).toList(), 'at': -1});
    await _resumeIfFinished(first);
    notifyListeners();
  }

  Future<void> _resumeIfFinished(int jumpToIndex) async {
    if (_ended) await _call('jumpTo', {'index': jumpToIndex});
  }

  Future<void> jumpTo(int i) async {
    if (i < 0 || i >= queue.length) return;
    await _call('jumpTo', {'index': i});
  }

  Future<void> removeAt(int i) async {
    if (i < 0 || i >= queue.length) return;
    if (queue.length == 1) {
      await stop();
      return;
    }
    queue.removeAt(i);
    if (i < index) index--;
    _localEditAt = DateTime.now();
    notifyListeners();
    await _call('removeAt', {'index': i});
  }

  Future<void> move(int from, int to) async {
    if (from == to || from < 0 || to < 0) return;
    if (from >= queue.length || to >= queue.length) return;
    final it = queue.removeAt(from);
    queue.insert(to, it);
    if (from == index) {
      index = to;
    } else if (from < index && to >= index) {
      index--;
    } else if (from > index && to <= index) {
      index++;
    }
    _localEditAt = DateTime.now();
    notifyListeners();
    await _call('move', {'from': from, 'to': to});
  }

  /// Play / pause. The native player decides and reports back; the buttons
  /// follow the reported state.
  Future<void> toggle() async {
    if (current == null) return;
    dlog('UI toggle: playing=$playing state=$_state');
    await _call('toggle');
  }

  double volume = 1; // PC only
  Future<void> setVolume(double v) {
    volume = v.clamp(0.0, 1.0).toDouble();
    if (Hive.isBoxOpen('pc')) Hive.box('pc').put('volume', volume);
    notifyListeners();
    return _call('setVolume', {'v': volume});
  }

  double _beforeMute = 1;
  Future<void> toggleMute() {
    if (volume == 0) return setVolume(_beforeMute);
    _beforeMute = volume;
    return setVolume(0);
  }

  Future<void> pause() => _call('pause');

  Future<void> next() => _call('next');

  /// Restarts the song after 3 s, otherwise goes to the previous one.
  Future<void> previous() => _call('previous');

  Future<void> seek(Duration d) {
    _position = d;
    _posStamp = _clock.elapsedMilliseconds;
    _posCtl.add(d);
    return _call('seekTo', {'ms': d.inMilliseconds});
  }

  // ---- Hold next / previous to fast-forward / rewind ----
  // While a button is held, the song keeps playing normally. Only the
  // position shown on the seek bar (scrub) moves; when the button is let go
  // the player jumps there and continues playing from the new spot.
  final ValueNotifier<Duration?> scrub = ValueNotifier<Duration?>(null);
  Timer? _scrubTimer;
  int _scrubDir = 0;
  int _scrubTicks = 0;

  void startScrub(bool forward) {
    final dur = duration;
    if (current == null || dur == null || dur == Duration.zero) return;
    _scrubTimer?.cancel();
    _scrubDir = forward ? 1 : -1;
    _scrubTicks = 0;
    scrub.value = _position;
    HapticFeedback.mediumImpact();
    _scrubTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final cur = scrub.value;
      if (cur == null) return;
      _scrubTicks++;
      // Starts at about 5x speed and speeds up the longer it is held (max 30x).
      final stepMs = min(3000, 500 + _scrubTicks * 20);
      final ms = clampInt(
          cur.inMilliseconds + _scrubDir * stepMs, 0, dur.inMilliseconds);
      scrub.value = Duration(milliseconds: ms);
    });
  }

  void _cancelScrub() {
    _scrubTimer?.cancel();
    _scrubTimer = null;
    scrub.value = null;
  }

  Future<void> endScrub() async {
    _scrubTimer?.cancel();
    _scrubTimer = null;
    final target = scrub.value;
    scrub.value = null;
    if (target == null) return;
    final dur = duration;
    if (_scrubDir > 0 &&
        dur != null &&
        target >= dur - const Duration(milliseconds: 300) &&
        hasNext) {
      await next(); // held all the way to the end
    } else {
      await seek(target);
    }
  }

  /// Shuffle button of the Now Playing screen: shuffles / restores the queue.
  Future<void> toggleShuffle() => shuffle ? restoreOriginalQueue() : shuffleQueue();

  /// True when there is an original order to go back to.
  bool get canRestoreQueue => _originalQueue != null;

  int _reorders = 0; // reorders still being sent to the native player
  DateTime _reorderedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void> _moveChain = Future<void>.value();

  /// Rearranges the queue into [target] (same items, new order) without
  /// interrupting the song that is playing. The whole list changes here in
  /// one step; the native player then gets the same moves, one press after
  /// the other.
  Future<void> _applyOrder(List<TrackRef> target) {
    final moves = <Map<String, int>>[];
    for (var i = 0; i < target.length && i < queue.length; i++) {
      if (identical(queue[i], target[i])) continue;
      final j = queue.indexWhere((e) => identical(e, target[i]), i);
      if (j < 0) continue;
      queue.insert(i, queue.removeAt(j));
      // i < j always: the song moves up.
      if (j == index) {
        index = i;
      } else if (i <= index && j > index) {
        index++;
      }
      moves.add({'from': j, 'to': i});
    }
    _localEditAt = DateTime.now();
    _reorders++;
    notifyListeners();
    return _moveChain = _moveChain.then((_) async {
      try {
        for (final m in moves) {
          await _call('move', m);
        }
      } finally {
        _reorders--;
        _localEditAt = _reorderedAt = DateTime.now();
      }
    });
  }

  /// Shuffles the queue: the song that plays stays first, every press puts
  /// all the other songs below it in a new random order.
  Future<void> shuffleQueue() async {
    final cur = current;
    if (cur == null || queue.length < 2) return;
    _originalQueue ??= List.of(queue);
    final rest = List.of(queue)..removeAt(index);
    rest.shuffle(Random());
    shuffle = true;
    await _applyOrder([cur, ...rest]);
    HapticFeedback.selectionClick();
  }

  /// Goes back to the order the queue had before it was shuffled.
  Future<void> restoreOriginalQueue() async {
    final orig = _originalQueue;
    if (orig == null || queue.isEmpty) {
      shuffle = false;
      notifyListeners();
      return;
    }
    // Only songs that are still queued, then anything added since.
    final left = List.of(queue);
    final target = <TrackRef>[];
    for (final r in orig) {
      final k = left.indexWhere((e) => identical(e, r));
      if (k >= 0) {
        target.add(r);
        left.removeAt(k);
      }
    }
    target.addAll(left);
    _originalQueue = null;
    shuffle = false;
    await _applyOrder(target);
  }

  Future<void> cycleLoop() async {
    final nextMode = loop == LoopMode.off
        ? LoopMode.all
        : (loop == LoopMode.all ? LoopMode.one : LoopMode.off);
    loop = nextMode;
    notifyListeners();
    // Media3: 0 = off, 1 = one, 2 = all.
    await _call('setRepeat', {
      'mode': nextMode == LoopMode.one ? 1 : (nextMode == LoopMode.all ? 2 : 0)
    });
  }

  Future<void> stop() async {
    _cancelScrub();
    queue = [];
    _originalQueue = null;
    shuffle = false;
    index = -1;
    playing = false;
    _localEditAt = DateTime.now();
    notifyListeners();
    await _call('stop');
  }

  @override
  void dispose() {
    _scrubTimer?.cancel();
    scrub.dispose();
    _posCtl.close();
    _durCtl.close();
    super.dispose();
  }
}
