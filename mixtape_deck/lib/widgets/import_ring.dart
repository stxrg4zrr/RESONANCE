import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// Circular progress shown while tapes are being imported: an open ring with a
/// small gap at the top, the percent in the middle, the tape name and
/// "x of N mixtapes" below it.
class ImportRing extends StatelessWidget {
  const ImportRing({
    super.key,
    required this.progress,
    required this.done,
    required this.total,
    this.onSkip,
    this.name,
    this.title,
    this.subtitle,
  });

  final double progress; // 0..1
  final int done;
  final int total;
  final String? name;
  final VoidCallback? onSkip;
  final String? title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0).toDouble();
    final heading = this.title ?? (name == null || name!.trim().isEmpty
        ? 'Importing music files'
        : 'Importing ${name!.trim()}');
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
      child: SizedBox(
        width: double.infinity,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 170,
            height: 170,
            // smooth growth between the steps (progress moves tape by tape)
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: p),
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) => CustomPaint(
                painter: _RingPainter(v, kOrange),
                child: Center(
                  child: Text(
                    '${(v * 100).round()}%',
                    style: const TextStyle(
                      fontFamily: kPoppins,
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            heading,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: kPoppins,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle ?? '$done of $total ${total == 1 ? 'mixtape' : 'mixtapes'}',
            style: const TextStyle(
              fontFamily: kPoppins,
              fontSize: 13,
              color: kMuted,
            ),
          ),
          if (onSkip != null)
          TextButton(onPressed: onSkip, child: const Text('Skip')),
        ],
      ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color);

  final double value; // 0..1
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.08;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke,
        size.height - stroke);
    // open ring: a small gap at the top, progress starts right of the gap
    const gap = 18 * math.pi / 180;
    const start = -math.pi / 2 + gap;
    const full = 2 * math.pi - 2 * gap;

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke
      ..color = color.withAlpha(0x40);
    canvas.drawArc(rect, start, full, false, track);

    final fill = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke
      ..color = color;
    if (value > 0.001) {
      canvas.drawArc(rect, start, full * value, false, fill);
    } else {
      // 0%: just the round dot at the start of the ring
      final c = Offset(
        rect.center.dx + rect.width / 2 * math.cos(start),
        rect.center.dy + rect.height / 2 * math.sin(start),
      );
      canvas.drawCircle(c, stroke / 2, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.color != color;
}
