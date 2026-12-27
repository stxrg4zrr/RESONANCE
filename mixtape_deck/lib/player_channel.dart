import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

/// The 'mixtapezz/player' channel. Android talks to the native Kotlin service;
/// iPhone and Windows answer the same calls with [_DartPlayer].
class PlayerChannel extends MethodChannel {
  const PlayerChannel() : super('mixtapezz/player');

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (Platform.isAndroid) return super.invokeMethod<T>(method, arguments);
    final args = (arguments as Map?) ?? const {};
    return await _DartPlayer.instance.handle(method, args) as T?;
  }

  @override
  void setMethodCallHandler(Future<dynamic> Function(MethodCall call)? handler) {
    if (Platform.isAndroid) return super.setMethodCallHandler(handler);
    _DartPlayer.instance.listener = handler;
  }
}

/// Keeps its own queue and loads one file at a time, which behaves the same
/// on both systems.
class _DartPlayer {
  _DartPlayer._() {
    _attach(_player);
    _ready = _load0();
    if (Platform.isIOS) {
      AudioSession.instance.then((s) => s.configure(const AudioSessionConfiguration.music()));
    }
    // Lock screen on iPhone, media flyout and media keys on Windows.
    AudioService.init(
      builder: () => _LockScreen(this),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.mixtape.mixtape_deck.audio', // Windows asks for it
        androidNotificationChannelName: 'Music playback',
      ),
    ).then((h) => _lock = h);
  }

  void _attach(AudioPlayer player) {
    player.positionStream.listen((_) {
      if (player != _player) return;
      _send('pos', {'p': _pos, 'd': _dur});
      _onPosition();
    });
    player.playerStateStream.listen((s) {
      if (player != _player) return;
      if (s.processingState == ProcessingState.completed) {
        _finished();
      } else {
        _report();
      }
    });
  }

  late final Future<void> _ready;
  _LockScreen? _lock;
  File? _file;
  Map<String, dynamic> _cfg = {};
  Map<String, dynamic> _plays = {};
  bool _counted = false;
  bool _stopAfterSong = false;
  Timer? _sleep, _fade;
  AudioPlayer? _old; // the song fading out

  Future<void> _load0() async {
    try {
      _file = File('${(await getApplicationSupportDirectory()).path}/player.json');
      final m = jsonDecode(await _file!.readAsString()) as Map;
      _cfg = Map<String, dynamic>.from(m['cfg'] as Map);
      _plays = Map<String, dynamic>.from(m['plays'] as Map);
    } catch (_) {} // first start: nothing saved yet
    _cfg.remove('nightcore'); // like Android, off after a restart
    _armSleep();
  }

  void _save() => _file?.writeAsString(jsonEncode({'cfg': _cfg, 'plays': _plays}));

  double get _speed =>
      _cfg['nightcore'] == true ? ((_cfg['modSpeed'] as num?) ?? 128) / 100 : 1.0;

  void _armSleep() {
    _sleep?.cancel();
    _stopAfterSong = false;
    final end = (_cfg['sleepEnd'] as num?)?.toInt() ?? 0;
    if (end <= 0) return;
    final left = end - DateTime.now().millisecondsSinceEpoch;
    if (left <= 0) {
      _cfg['sleepEnd'] = 0;
      return;
    }
    _sleep = Timer(Duration(milliseconds: left), () async {
      if (_cfg['sleepLast'] == true) {
        _stopAfterSong = true;
        return;
      }
      _cfg['sleepEnd'] = 0;
      _save();
      _endFade();
      await _player.pause();
      _report();
    });
  }

  void _onPosition() {
    if (_index < 0 || !_player.playing || _dur <= 0) return;
    if (!_counted && (_pos > 30000 || _pos > _dur ~/ 2)) {
      _counted = true;
      final id = _queue[_index]['id'] as String;
      final n = ((_plays[id] as List?)?.first as int?) ?? 0;
      _plays[id] = [n + 1, DateTime.now().millisecondsSinceEpoch];
      _save();
      _send('plays', const {});
    }
    final ms = (_cfg['cfMs'] as num?)?.toInt() ?? 3000;
    final last = _index >= _queue.length - 1;
    if (_cfg['cf'] == true && _old == null && _repeat != 1 && !_stopAfterSong &&
        (!last || _repeat == 2) && _dur > ms * 2 && _dur - _pos <= ms) {
      _crossfade(last ? 0 : _index + 1, ms);
    }
  }

  Future<void> _crossfade(int next, int ms) async {
    final old = _old = _player;
    final fresh = AudioPlayer();
    _player = fresh;
    _index = next;
    _counted = false;
    _attach(fresh);
    try {
      await fresh.setVolume(0);
      await fresh.setSpeed(_speed);
      await fresh.setAudioSource(AudioSource.uri(Uri.parse(_queue[next]['uri'] as String)));
    } catch (e) {
      _send('log', 'crossfade failed: $e');
    }
    if (_old != old) return; // skipped or paused while loading
    _play();
    var step = 0;
    _fade = Timer.periodic(Duration(milliseconds: ms ~/ 20), (_) {
      step++;
      fresh.setVolume(_volume * step / 20);
      old.setVolume(_volume * (1 - step / 20));
      if (step >= 20) _endFade();
    });
    _report();
  }

  void _endFade() {
    _fade?.cancel();
    _old?.dispose();
    _old = null;
    _player.setVolume(_volume);
  }

  static final _DartPlayer instance = _DartPlayer._();

  AudioPlayer _player = AudioPlayer();
  double _volume = 1; // PC volume slider
  final List<Map> _queue = [];
  int _index = -1;
  int _repeat = 0; // 0 off, 1 one, 2 all
  bool _ended = false;
  bool _finishing = false;
  int _load = 0;
  Future<dynamic> Function(MethodCall call)? listener;

  int get _pos => _player.position.inMilliseconds;
  int get _dur => _player.duration?.inMilliseconds ?? 0;

  void _send(String method, Object args) => listener?.call(MethodCall(method, args));

  Map<String, Object> _state() => {
        'count': _queue.length,
        'index': _index,
        'playing': _player.playing && !_ended,
        'state': _ended ? 'ended' : (_index < 0 ? 'idle' : 'ready'),
        'shuffle': false,
        'repeat': _repeat,
        'p': _pos,
        'd': _dur,
      };

  void _report() {
    _send('state', _state());
    _lock?.show(_index < 0 ? null : _queue[_index], _player.playing && !_ended, _player.position,
        _player.duration, _player.speed);
  }

  /// play() only completes when playback stops, so it is never awaited.
  void _play() => unawaited(_player.play());

  Future<void> _open(int i, {bool play = true}) async {
    if (i < 0 || i >= _queue.length) return;
    final load = ++_load;
    _endFade();
    _index = i;
    _ended = false;
    _counted = false;
    try {
      await _player.setSpeed(_speed);
      await _player.setAudioSource(AudioSource.uri(Uri.parse(_queue[i]['uri'] as String)));
      if (load != _load) return; // a newer song was picked meanwhile
      if (play) _play();
    } catch (e) {
      _send('log', 'could not open song: $e');
    }
    _report();
  }

  Future<void> _finished() async {
    if (_finishing || _ended || _index < 0) return;
    _finishing = true;
    if (_stopAfterSong) {
      _stopAfterSong = false;
      _cfg['sleepEnd'] = 0;
      _save();
      _ended = true;
      await _player.pause();
      _report();
    } else if (_repeat == 1) {
      _counted = false;
      await _player.seek(Duration.zero);
      _play();
    } else if (_index < _queue.length - 1) {
      await _open(_index + 1);
    } else if (_repeat == 2) {
      await _open(0);
    } else {
      _ended = true;
      await _player.pause();
      _report();
    }
    _finishing = false;
  }

  Future<void> _clear() async {
    _load++;
    _endFade();
    _queue.clear();
    _index = -1;
    _ended = false;
    await _player.stop();
  }

  Future<Object?> handle(String method, Map a) async {
    await _ready;
    if (const ['pause', 'toggle', 'seekTo'].contains(method)) _endFade();
    switch (method) {
      case 'getPlayCounts':
        return jsonEncode(_plays);
      case 'getPlayback':
        return <String, dynamic>{..._cfg, 'now': DateTime.now().millisecondsSinceEpoch};
      case 'setPlayback':
        for (final e in a.entries) {
          if (e.key != 'sleepMinutes' && e.value != null) _cfg[e.key as String] = e.value;
        }
        final min = (a['sleepMinutes'] as num?)?.toInt();
        if (min != null) {
          _cfg['sleepEnd'] = min <= 0 ? 0 : DateTime.now().millisecondsSinceEpoch + min * 60000;
        }
        if (min != null || a.containsKey('sleepLast')) _armSleep();
        await _player.setSpeed(_speed);
        _save();
      case 'setQueue':
        _queue
          ..clear()
          ..addAll((a['items'] as List).cast<Map>());
        await _open(a['start'] as int? ?? 0);
      case 'play':
        _play();
      case 'pause':
        await _player.pause();
      case 'toggle':
        _player.playing ? await _player.pause() : _play();
      case 'stop':
        await _clear();
      case 'next':
        if (_index < _queue.length - 1) {
          await _open(_index + 1);
        } else if (_repeat == 2) {
          await _open(0);
        }
      case 'previous':
        if (_pos > 3000 || _index <= 0) {
          await _player.seek(Duration.zero);
        } else {
          await _open(_index - 1);
        }
      case 'seekTo':
        _ended = false;
        await _player.seek(Duration(milliseconds: (a['ms'] as num).toInt()));
      case 'jumpTo':
        await _open(a['index'] as int);
      case 'setVolume':
        _volume = (a['v'] as num).toDouble();
        await _player.setVolume(_volume);
      case 'setRepeat':
        _repeat = a['mode'] as int;
      case 'addItems':
        final at = a['at'] as int? ?? -1;
        final items = (a['items'] as List).cast<Map>();
        if (at < 0 || at > _queue.length) {
          _queue.addAll(items);
        } else {
          _queue.insertAll(at, items);
          if (at <= _index) _index += items.length;
        }
      case 'removeAt':
        final i = a['index'] as int;
        if (i < 0 || i >= _queue.length) break;
        _queue.removeAt(i);
        if (i < _index) {
          _index--;
        } else if (i == _index) {
          if (_queue.isEmpty) {
            await _clear();
          } else {
            await _open(i.clamp(0, _queue.length - 1), play: _player.playing);
          }
        }
      case 'move':
        final from = a['from'] as int, to = a['to'] as int;
        if (from < 0 || from >= _queue.length || to < 0 || to >= _queue.length) break;
        final current = _index < 0 ? null : _queue[_index];
        _queue.insert(to, _queue.removeAt(from));
        if (current != null) _index = _queue.indexWhere((e) => identical(e, current));
      case 'getState':
        return <String, dynamic>{..._state(), 'ids': [for (final e in _queue) e['id'] as String]};
      default:
        return null; // level meter: Android only
    }
    _report();
    return null;
  }
}

/// iPhone lock screen and Windows media controls.
class _LockScreen extends BaseAudioHandler {
  _LockScreen(this.p);
  final _DartPlayer p;

  void show(Map? item, bool playing, Duration position, Duration? duration, double speed) {
    if (item == null) {
      playbackState.add(PlaybackState());
      return;
    }
    final art = item['art'] as String?;
    mediaItem.add(MediaItem(
        id: item['id'] as String,
        title: item['title'] as String,
        artist: item['artist'] as String?,
        album: item['album'] as String?,
        duration: duration,
        artUri: art == null ? null : Uri.parse(art)));
    playbackState.add(PlaybackState(
        controls: [MediaControl.skipToPrevious, playing ? MediaControl.pause : MediaControl.play, MediaControl.skipToNext],
        systemActions: const {MediaAction.seek},
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
        speed: speed));
  }

  @override
  Future<void> play() => p.handle('play', const {});
  @override
  Future<void> pause() => p.handle('pause', const {});
  @override
  Future<void> skipToNext() => p.handle('next', const {});
  @override
  Future<void> skipToPrevious() => p.handle('previous', const {});
  @override
  Future<void> seek(Duration position) => p.handle('seekTo', {'ms': position.inMilliseconds});
}
