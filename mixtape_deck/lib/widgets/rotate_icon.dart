import 'dart:math';

import 'package:flutter/material.dart';

/// Flip-screen glyph: a faded upright phone, a solid one lying down and a turn arrow.
class RotateIcon extends StatelessWidget {
  const RotateIcon({super.key, required this.color, required this.size});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _RotatePainter(color));
}

class _RotatePainter extends CustomPainter {
  const _RotatePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    Paint pen(Color c) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = c;
    const flat = Rect.fromLTWH(6, 33, 54, 28);
    // The upright phone stops where the flat one begins, so they never stack.
    canvas.save();
    canvas.clipRect(const Rect.fromLTWH(0, 0, 64, 30));
    canvas.drawRRect(RRect.fromLTRBR(6, 6, 35, 58, const Radius.circular(9)), pen(color.withOpacity(color.opacity * .4)));
    canvas.restore();
    canvas.drawRRect(RRect.fromRectAndRadius(flat, const Radius.circular(10)), pen(color));
    // Quarter turn from the top, ending in a head that points down.
    canvas.drawArc(Rect.fromCircle(center: const Offset(42, 23), radius: 15), -pi / 2, pi / 2, false, pen(color));
    final head = Path()
      ..moveTo(50, 22)
      ..lineTo(64, 22)
      ..lineTo(57, 29)
      ..close();
    canvas.drawPath(head, Paint()..color = color);
    canvas.drawPath(head, pen(color)..strokeWidth = 3..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_RotatePainter old) => old.color != color;
}
