import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Small moving sound wave shown next to the song that is playing.
/// Bars rise and fall in a travelling wave; when paused the wave eases down
/// to a small calm shape and stops.
class PlayingWave extends StatefulWidget {
  const PlayingWave({super.key, required this.playing, required this.color});

  final bool playing;
  final Color color;

  @override
  State<PlayingWave> createState() => _PlayingWaveState();
}

class _PlayingWaveState extends State<PlayingWave> with TickerProviderStateMixin {
  late final AnimationController _phase =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));
  late final AnimationController _amp = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
      value: widget.playing ? 1.0 : 0.0);

  @override
  void initState() {
    super.initState();
    if (widget.playing) _phase.repeat();
  }

  @override
  void didUpdateWidget(covariant PlayingWave old) {
    super.didUpdateWidget(old);
    if (widget.playing == old.playing) return;
    if (widget.playing) {
      _phase.repeat();
      _amp.animateTo(1.0, curve: Curves.easeOut);
    } else {
      _amp.animateTo(0.0, curve: Curves.easeOut).whenComplete(() {
        if (mounted && !widget.playing) _phase.stop();
      });
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    _amp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(22, 20),
        painter: _WavePainter(_phase, _amp, widget.color),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.phase, this.amp, this.color) : super(repaint: Listenable.merge([phase, amp]));

  final Animation<double> phase;
  final Animation<double> amp;
  final Color color;

  static const int bars = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    const barW = 3.0;
    final gap = (size.width - bars * barW) / (bars - 1);
    final a = amp.value;
    for (var i = 0; i < bars; i++) {
      // two sines of different speed so it feels like a flowing wave, not a metronome
      final p = phase.value * 2 * math.pi;
      final s1 = math.sin(p - i * 0.95);
      final s2 = math.sin(2 * p - i * 1.7 + 1.2);
      final v = (0.5 + 0.5 * (0.72 * s1 + 0.28 * s2)).clamp(0.0, 1.0);
      final level = 0.22 + (0.78 * v - 0.0) * a; // 0.22 = calm resting height
      final h = size.height * level.clamp(0.22, 1.0);
      final x = i * (barW + gap);
      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, (size.height - h) / 2, barW, h),
        const Radius.circular(barW / 2),
      );
      canvas.drawRRect(r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) => old.color != color;
}
