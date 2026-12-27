import '../player_channel.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show MethodChannel;

/// Live loudness of the song that is playing (bass / mids / highs), asked from
/// the native player 25 times a second and smoothed for drawing. Everything
/// that moves with the music (the glow, the spectrum bars, the loudness graph)
/// listens to one of these. No microphone permission: the numbers come from the
/// player's own audio chain (native/LevelMeter.kt).
class LevelsFeed extends ChangeNotifier {
  LevelsFeed(TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick)..start();
    _poll = Timer.periodic(const Duration(milliseconds: 40), (_) => _fetch());
  }

  static const MethodChannel _ch = PlayerChannel();

  late final Ticker _ticker;
  Timer? _poll;
  bool _busy = false;
  bool _dead = false;

  /// Set by the screen: false = paused (the glow only breathes).
  bool playing = false;

  /// Smoothed 0..1 levels: bass, mids, highs.
  final List<double> v = [0, 0, 0];

  /// The same as whole percents, refreshed ~8 times a second (readable text).
  final List<int> pct = [0, 0, 0];

  /// Overall loudness, one sample every 250 ms, newest last (60 s = 240).
  final List<double> history = [];

  double time = 0; // seconds
  double alive = 0; // 1 playing .. 0 paused

  final List<double> _target = [0, 0, 0];
  Duration _last = Duration.zero;
  double _lastHist = 0, _lastPct = 0;

  double get overall => v[0] * 0.45 + v[1] * 0.35 + v[2] * 0.20;

  Future<void> _fetch() async {
    if (_busy || _dead) return;
    if (!playing) {
      _target[0] = _target[1] = _target[2] = 0;
      return;
    }
    _busy = true;
    try {
      final r = await _ch.invokeMethod<List<dynamic>>('getLevels');
      if (r != null && r.length >= 3) {
        // different gains per band: highs are naturally much quieter
        _target[0] = _shape((r[0] as num).toDouble() * 3.4);
        _target[1] = _shape((r[1] as num).toDouble() * 5.0);
        _target[2] = _shape((r[2] as num).toDouble() * 11.0);
      }
    } catch (_) {
      // no native player: everything just breathes
    } finally {
      _busy = false;
    }
  }

  static double _shape(double x) => math.pow(x.clamp(0.0, 1.0), 0.72).toDouble();

  void _onTick(Duration now) {
    if (_dead) return;
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = now;
    for (var i = 0; i < 3; i++) {
      final t = _target[i];
      final cur = v[i];
      // fast attack, slow release: punches on beats, falls softly
      final k = t > cur ? 18.0 : 3.6;
      v[i] = cur + (t - cur) * (1 - math.exp(-k * dt));
    }
    time = now.inMicroseconds / 1e6;
    final goal = playing ? 1.0 : 0.0;
    alive += (goal - alive) * (1 - math.exp(-2.2 * dt));

    if (time - _lastHist >= 0.25) {
      _lastHist = time;
      history.add(overall);
      if (history.length > 240) history.removeAt(0);
    }
    if (time - _lastPct >= 0.12) {
      _lastPct = time;
      for (var i = 0; i < 3; i++) {
        pct[i] = (v[i] * 100).round();
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _dead = true;
    _poll?.cancel();
    _ticker.dispose();
    super.dispose();
  }
}

/// A soft, Gemini-style colour glow rising from the bottom of the screen that
/// moves with the song: bass swells the left, mids the middle, highs the right.
/// Colours are built from [color] (the app colour).
class GlowVisualizer extends StatelessWidget {
  const GlowVisualizer({super.key, required this.feed, required this.color});

  final LevelsFeed feed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(painter: _GlowPainter(feed, color), size: Size.infinite),
      ),
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.l, this.color) : super(repaint: l);

  final LevelsFeed l;
  final Color color;

  Color _shift(double deg, double light) {
    final h = HSLColor.fromColor(color);
    return HSLColor.fromAHSL(
      1,
      ((h.hue + deg) % 360 + 360) % 360,
      h.saturation < 0.4 ? 0.7 : h.saturation.clamp(0.55, 1.0),
      light,
    ).toColor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final t = l.time;
    final breathe = 0.5 + 0.5 * math.sin(t * 0.9);

    // soft floor wash
    final wash = Rect.fromLTWH(0, h * 0.40, w, h * 0.60);
    canvas.drawRect(
      wash,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withAlpha(0), color.withAlpha((0x1C + 0x10 * breathe).round())],
        ).createShader(wash),
    );

    // x position, driving band, colour shift, wobble speed
    const blobs = <(double, int, double, double)>[
      (0.04, 0, -34, 0.7),
      (0.24, 0, 0, 1.1),
      (0.44, 1, 28, 0.9),
      (0.62, 1, 56, 1.3),
      (0.80, 2, 16, 1.0),
      (0.98, 2, -20, 0.8),
    ];
    final strength = 0.30 + 0.70 * l.alive;

    for (var i = 0; i < blobs.length; i++) {
      final (fx, band, shift, speed) = blobs[i];
      final lvl = l.v[band];
      final wob = 0.5 + 0.5 * math.sin(t * speed * 1.7 + i * 1.9);
      final rx = w * (0.30 + 0.10 * lvl + 0.04 * wob);
      final ry = h * (0.10 + 0.05 * breathe * (1 - l.alive * 0.5) + 0.30 * lvl * strength + 0.02 * wob);
      final cx = w * fx + math.sin(t * 0.5 * speed + i) * w * 0.03;
      final c = _shift(shift, 0.54 + 0.10 * lvl);
      final a = ((0.34 + 0.55 * lvl) * (0.55 + 0.45 * l.alive)).clamp(0.0, 0.95);

      canvas.save();
      canvas.translate(cx, h + ry * 0.12);
      canvas.scale(1, ry / rx);
      canvas.drawCircle(
        Offset.zero,
        rx,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = RadialGradient(
            colors: [
              c.withAlpha((a * 255).round()),
              c.withAlpha((a * 110).round()),
              c.withAlpha(0),
            ],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: rx)),
      );
      canvas.restore();
    }

    // thin bright line along the very bottom, like the light source
    final glowLine = (0.25 + 0.55 * ((l.v[0] + l.v[1] + l.v[2]) / 3)) * (0.5 + 0.5 * l.alive);
    final lineRect = Rect.fromLTWH(0, h - 2, w, 2);
    canvas.drawRect(
      lineRect,
      Paint()
        ..shader = LinearGradient(colors: [
          _shift(-34, 0.6).withAlpha(0),
          _shift(0, 0.65).withAlpha((glowLine * 255).round()),
          _shift(56, 0.65).withAlpha((glowLine * 255).round()),
          _shift(16, 0.6).withAlpha(0),
        ]).createShader(lineRect),
    );
  }

  @override
  bool shouldRepaint(covariant _GlowPainter o) => o.color != color || o.l != l;
}
