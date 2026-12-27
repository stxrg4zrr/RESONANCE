import 'player_channel.dart';
import 'dart:async' show Timer, unawaited;
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:hive_flutter/hive_flutter.dart';

/// A saved Audiomod preset: just a name, a play speed and a pitch.
class ModPreset {
  const ModPreset(this.id, this.name, this.speed, this.pitch);
  final String id;
  final String name;
  final int speed; // percent, 50..200
  final int pitch; // semitones, -12..12

  Map<String, Object?> toJson() =>
      {'id': id, 'name': name, 'speed': speed, 'pitch': pitch};

  static ModPreset? fromJson(Object? o) {
    if (o is! Map) return null;
    final id = o['id'], name = o['name'], sp = o['speed'], pi = o['pitch'];
    if (id is! String || name is! String || sp is! num || pi is! num) return null;
    return ModPreset(id, name, sp.round().clamp(50, 200), pi.round().clamp(-12, 12));
  }
}

/// Settings -> Playback settings and Sleep timer.
///
/// The real values live in the native side (SharedPreferences read by the
/// PlaybackService), so they also work when the app screen is closed. This is
/// only the remote control + a copy for the screens to show.
///
/// There is no "gapless" switch on purpose: gapless (0 ms) playback is how the
/// native player always works.
class PlaybackSettings extends ChangeNotifier {
  PlaybackSettings() {
    unawaited(load());
  }

  static const MethodChannel _ch = PlayerChannel();

  bool mix = false; // play together with other apps
  bool crossfade = false;
  int crossfadeSec = 3;
  bool mono = false;
  /// True while the Audiomod is on (Nightcore, or any speed / pitch from the
  /// Audiomod screen). The star on the Now Playing screen shows this.
  bool nightcore = false;
  int modSpeed = 128; // Audiomod play speed in percent (Nightcore: 128)
  int modPitch = 2; // Audiomod pitch in semitones (Nightcore: +2)
  List<ModPreset> presets = []; // saved by the user (Save preset)
  /// Tape mode: pitch follows speed like a record / tape (faster = higher).
  bool tapeMode = false;
  /// True while "Hold to hear the original" is pressed.
  bool bypass = false;
  int bass = 0; // bass boost 0..100 %
  int gain = 0; // volume boost 0..9 dB
  Timer? _fxTimer;
  Box<String>? _presetBox;
  Timer? _modTimer;

  static const int nightcoreSpeed = 128;
  static const int nightcorePitch = 2;
  bool sleepLast = false; // sleep timer: let the current song finish
  DateTime? sleepEnd; // null = off
  int sleepPickedMin = 0; // which option started the running timer (for the check mark)

  /// Time left on the sleep timer (null = off or already over).
  Duration? get sleepLeft {
    final e = sleepEnd;
    if (e == null) return null;
    final d = e.difference(DateTime.now());
    return d.isNegative ? null : d;
  }

  Future<void> load() async {
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('getPlayback');
      if (m == null) return;
      mix = m['mix'] == true;
      crossfade = m['cf'] == true;
      crossfadeSec = (((m['cfMs'] as num?) ?? 3000) / 1000).round().clamp(1, 12);
      mono = m['mono'] == true;
      nightcore = m['nightcore'] == true;
      modSpeed = (((m['modSpeed'] as num?) ?? 128).round()).clamp(50, 200);
      modPitch = (((m['modPitch'] as num?) ?? 2).round()).clamp(-12, 12);
      bass = (((m['bass'] as num?) ?? 0).round()).clamp(0, 100);
      gain = (((m['gain'] as num?) ?? 0).round()).clamp(0, 9);
      sleepLast = m['sleepLast'] == true;
      final end = (m['sleepEnd'] as num?)?.toInt() ?? 0;
      sleepEnd = end > 0 ? DateTime.fromMillisecondsSinceEpoch(end) : null;
      if (sleepEnd != null && sleepEnd!.isBefore(DateTime.now())) sleepEnd = null;
      notifyListeners();
    } catch (_) {}
    await _loadPresets();
  }

  Future<void> _loadPresets() async {
    try {
      final box = _presetBox ??= await Hive.openBox<String>('mod_presets');
      tapeMode = box.get('tape') == '1';
      final raw = box.get('list');
      if (raw != null) {
        presets = (jsonDecode(raw) as List)
            .map(ModPreset.fromJson)
            .whereType<ModPreset>()
            .toList();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _savePresets() async {
    try {
      final box = _presetBox ??= await Hive.openBox<String>('mod_presets');
      await box.put('list', jsonEncode(presets.map((p) => p.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> _send(Map<String, Object?> args) async {
    try {
      await _ch.invokeMethod('setPlayback', args);
    } catch (_) {}
  }

  void setMix(bool v) {
    mix = v;
    notifyListeners();
    unawaited(_send({'mix': v}));
  }

  void setCrossfade(bool v) {
    crossfade = v;
    notifyListeners();
    unawaited(_send({'cf': v, 'cfMs': crossfadeSec * 1000}));
  }

  void setCrossfadeSec(int s) {
    crossfadeSec = s.clamp(1, 12);
    notifyListeners();
    unawaited(_send({'cfMs': crossfadeSec * 1000}));
  }

  void setMono(bool v) {
    mono = v;
    notifyListeners();
    unawaited(_send({'mono': v}));
  }

  /// The star: on = Nightcore (128%, +2), off = back to normal.
  void setNightcore(bool v) {
    _modTimer?.cancel();
    nightcore = v;
    if (v) {
      modSpeed = nightcoreSpeed;
      modPitch = nightcorePitch;
    }
    notifyListeners();
    unawaited(_send({'nightcore': v, 'modSpeed': modSpeed, 'modPitch': modPitch}));
  }

  /// Audiomod screen: set speed (percent) and pitch (semitones). The mod is on
  /// whenever either one differs from normal (100% / 0). While a slider is
  /// dragged the native side is updated at most every ~90 ms.
  void setMod({int? speed, int? pitch, bool flush = false}) {
    modSpeed = (speed ?? modSpeed).clamp(50, 200);
    // Tape mode: a speed change drags the pitch with it (12 * log2(speed)).
    if (tapeMode && speed != null && pitch == null) pitch = pitchForSpeed(modSpeed);
    modPitch = (pitch ?? modPitch).clamp(-12, 12);
    nightcore = modSpeed != 100 || modPitch != 0;
    notifyListeners();
    if (flush) {
      _modTimer?.cancel();
      _modTimer = null;
      _sendMod();
    } else {
      _modTimer ??= Timer(const Duration(milliseconds: 90), () {
        _modTimer = null;
        _sendMod();
      });
    }
  }

  void _sendMod() => unawaited(
      _send({'modSpeed': modSpeed, 'modPitch': modPitch, 'nightcore': nightcore}));

  void setBass(int v, {bool flush = false}) {
    bass = v.clamp(0, 100);
    notifyListeners();
    _sendFx(flush);
  }

  void setGain(int v, {bool flush = false}) {
    gain = v.clamp(0, 9);
    notifyListeners();
    _sendFx(flush);
  }

  void _sendFx(bool flush) {
    if (flush) {
      _fxTimer?.cancel();
      _fxTimer = null;
      unawaited(_send({'bass': bass, 'gain': gain}));
    } else {
      _fxTimer ??= Timer(const Duration(milliseconds: 90), () {
        _fxTimer = null;
        unawaited(_send({'bass': bass, 'gain': gain}));
      });
    }
  }

  /// Everything Audiomod changed, back to normal.
  void resetAll() {
    bass = 0;
    gain = 0;
    _fxTimer?.cancel();
    _fxTimer = null;
    unawaited(_send({'bass': 0, 'gain': 0}));
    resetMod();
  }

  /// The pitch (semitones) a record / tape would have at this speed.
  static int pitchForSpeed(int speedPct) =>
      (12 * (math.log(speedPct / 100) / math.ln2)).round().clamp(-12, 12);

  void setTapeMode(bool v) {
    tapeMode = v;
    if (v) {
      setMod(pitch: pitchForSpeed(modSpeed), flush: true);
    } else {
      notifyListeners();
    }
    () async {
      try {
        final box = _presetBox ??= await Hive.openBox<String>('mod_presets');
        await box.put('tape', v ? '1' : '0');
      } catch (_) {}
    }();
  }

  /// "Hold to hear the original": the mod is switched off while held and comes
  /// back exactly as it was when released.
  void setBypass(bool v) {
    if (bypass == v) return;
    bypass = v;
    notifyListeners();
    _modTimer?.cancel();
    _modTimer = null;
    unawaited(_send({
      'modSpeed': modSpeed,
      'modPitch': modPitch,
      'nightcore': v ? false : nightcore,
    }));
  }

  /// Keep a saved preset but change its name and / or its values.
  void updatePreset(String id, {String? name, int? speed, int? pitch}) {
    presets = [
      for (final p in presets)
        if (p.id == id)
          ModPreset(
            p.id,
            (name == null || name.trim().isEmpty) ? p.name : name.trim(),
            speed ?? p.speed,
            pitch ?? p.pitch,
          )
        else
          p,
    ];
    notifyListeners();
    unawaited(_savePresets());
  }

  /// Audiomod "Reset": normal speed, normal pitch, mod off.
  void resetMod() => setMod(speed: 100, pitch: 0, flush: true);

  bool isActive(ModPreset p) => nightcore && modSpeed == p.speed && modPitch == p.pitch;

  void applyPreset(ModPreset p) => setMod(speed: p.speed, pitch: p.pitch, flush: true);

  void savePreset(String name, int speed, int pitch) {
    final n = name.trim().isEmpty ? 'My mod' : name.trim();
    presets = [
      ...presets,
      ModPreset(DateTime.now().microsecondsSinceEpoch.toString(), n, speed, pitch),
    ];
    notifyListeners();
    unawaited(_savePresets());
  }

  void deletePreset(String id) {
    presets = presets.where((p) => p.id != id).toList();
    notifyListeners();
    unawaited(_savePresets());
  }

  @override
  void dispose() {
    _modTimer?.cancel();
    _fxTimer?.cancel();
    super.dispose();
  }

  void setSleepLast(bool v) {
    sleepLast = v;
    notifyListeners();
    unawaited(_send({'sleepLast': v}));
  }

  /// Start the sleep timer ([minutes] > 0) or turn it off (0).
  void setSleepMinutes(int minutes) {
    sleepEnd = minutes > 0
        ? DateTime.now().add(Duration(minutes: minutes))
        : null;
    sleepPickedMin = minutes > 0 ? minutes : 0;
    notifyListeners();
    unawaited(_send({'sleepLast': sleepLast, 'sleepMinutes': minutes}));
  }
}
