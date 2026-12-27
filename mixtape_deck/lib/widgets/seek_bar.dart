import 'package:flutter/material.dart';

import '../theme.dart';
import '../utils.dart';

/// Thick orange progress bar with a straight vertical line as the thumb.
class SeekBar extends StatefulWidget {
  const SeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.color,
  });

  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color? color; // default: app color

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _drag;

  double get _fraction {
    if (_drag != null) return _drag!;
    final total = widget.duration.inMilliseconds;
    if (total <= 0) return 0;
    return (widget.position.inMilliseconds / total).clamp(0.0, 1.0).toDouble();
  }

  double _at(double dx, double width) =>
      width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0).toDouble();

  void _commit(double f) {
    final ms = (widget.duration.inMilliseconds * f).round();
    widget.onSeek(Duration(milliseconds: ms));
  }

  @override
  Widget build(BuildContext context) {
    final shownPos = _drag != null
        ? Duration(milliseconds: (widget.duration.inMilliseconds * _drag!).round())
        : widget.position;

    return Column(
      children: [
        SizedBox(
          height: 44,
          child: LayoutBuilder(
            builder: (context, c) {
              final w = c.maxWidth;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _commit(_at(d.localPosition.dx, w)),
                onHorizontalDragStart: (d) =>
                    setState(() => _drag = _at(d.localPosition.dx, w)),
                onHorizontalDragUpdate: (d) =>
                    setState(() => _drag = _at(d.localPosition.dx, w)),
                onHorizontalDragEnd: (_) {
                  final f = _drag;
                  setState(() => _drag = null);
                  if (f != null) _commit(f);
                },
                child: CustomPaint(
                  size: Size(w, 44),
                  painter: _BarPainter(_fraction, _drag != null, widget.color ?? kOrange),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(fmtDuration(shownPos),
                  style: const TextStyle(color: kMuted, fontSize: 13)),
              Text(fmtDuration(widget.duration),
                  style: const TextStyle(color: kMuted, fontSize: 13)),
            ],
          ),
        ),
      ],
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.f, this.dragging, this.color);
  final double f;
  final bool dragging;
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    const h = 8.0; // bar thickness
    const lineW = 5.0; // thumb: a straight vertical line
    const gap = 7.0; // space between the fill, the line and the rest
    final lineH = dragging ? 36.0 : 30.0;
    final cy = s.height / 2;
    const round = Radius.circular(h / 2);
    const small = Radius.circular(2);

    final tx = lineW / 2 + (s.width - lineW) * f;
    final fillEnd = tx - lineW / 2 - gap;
    final restStart = tx + lineW / 2 + gap;

    // Played part: round on the left, straight cut before the line.
    if (fillEnd > 1) {
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(0, cy - h / 2, fillEnd, cy + h / 2,
            topLeft: round, bottomLeft: round, topRight: small, bottomRight: small),
        Paint()..color = color,
      );
    }

    // Rest of the song: straight cut after the line, round on the right,
    // with a small dot at its end.
    if (restStart < s.width - 1) {
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(restStart, cy - h / 2, s.width, cy + h / 2,
            topLeft: small, bottomLeft: small, topRight: round, bottomRight: round),
        Paint()..color = const Color(0xFF303030),
      );
      if (s.width - restStart > 24) {
        canvas.drawCircle(Offset(s.width - 10, cy), 2.6, Paint()..color = color);
      }
    }

    // Thumb: straight line.
    canvas.drawRRect(
      RRect.fromLTRBR(tx - lineW / 2, cy - lineH / 2, tx + lineW / 2,
          cy + lineH / 2, Radius.circular(lineW / 2)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.f != f || old.dragging != dragging || old.color != color;
}
