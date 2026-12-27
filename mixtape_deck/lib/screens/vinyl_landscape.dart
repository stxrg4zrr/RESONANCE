import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../player_controller.dart';
import '../widgets/cover_image.dart';

/// What one sleeve + record pair shows. Kept so the old pair can slide away.
class _Pair {
  const _Pair(this.id, this.index, this.cover, this.title, this.artist, this.color, this.disc, this.shine);
  final String? id, cover;
  final int index;
  final String title, artist;
  final Color color;
  final Widget disc;
  final ImageProvider? shine;
}

/// Landscape: sleeve on the left, record over its edge, tonearm on the right.
class VinylLandscape extends StatefulWidget {
  const VinylLandscape({
    super.key,
    required this.pc,
    required this.angle,
    required this.disc,
    required this.shine,
    required this.arm,
    required this.labelColor,
    required this.onTap,
    required this.needle,
    required this.onCenter,
    required this.onLabel,
    required this.onNeedleDrag,
    required this.onNeedleDrop,
  });
  final PlayerController pc;
  final ValueNotifier<double> angle;
  final Widget disc;
  final ImageProvider? shine;
  final Widget Function(double scale, [bool plate]) arm;
  final Color labelColor;
  final VoidCallback onTap, onCenter, onLabel, onNeedleDrop;
  final ValueNotifier<double> needle; // arm angle
  final ValueChanged<Offset> onNeedleDrag; // finger position seen from the pivot

  @override
  State<VinylLandscape> createState() => _VinylLandscapeState();
}

class _VinylLandscapeState extends State<VinylLandscape> with TickerProviderStateMixin {
  late final AnimationController _change =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: 1);
  late final AnimationController _slide =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 650), value: 1);
  bool _open = true; // record out of the sleeve
  Offset? _down; // where the finger landed on the needle
  bool _dragging = false;
  late _Pair _now = _read();
  _Pair? _old;
  double _dx = 0; // sleeve pulled by the finger
  bool _held = false;

  _Pair _read() {
    final ref = widget.pc.current;
    return _Pair(ref?.track.id, widget.pc.index, ref?.album.coverPath, ref?.track.title ?? 'Nothing playing',
        ref?.album.artist ?? '', widget.labelColor, widget.disc, widget.shine);
  }

  @override
  void didUpdateWidget(covariant VinylLandscape old) {
    super.didUpdateWidget(old);
    final next = _read();
    if (next.id != _now.id) {
      _old = _now;
      _change.forward(from: 0);
      _open = true; // the new record arrives out of its sleeve
      _slide.value = 1;
    }
    _now = next;
  }

  @override
  void dispose() {
    _change.dispose();
    _slide.dispose();
    super.dispose();
  }

  void _toggleSleeve() {
    if (_slide.isAnimating || _change.isAnimating) return;
    setState(() => _open = !_open);
    _slide.forward(from: 0);
  }

  /// Sleeve position and tilt, how far the turntable sits left of its open
  /// place, and whether the record lies over the sleeve. The sleeve swings out
  /// far enough to clear the record, then comes back.
  ({double left, double tilt, double shift, bool over}) _pose(double w, double h) {
    final shut = w * .21, rest = w * .15;
    final tucked = shut + h * .8 - w * .63; // record centre on the sleeve's edge
    final t = _slide.value;
    double part(double a, double b, [Curve c = Curves.easeInOut]) => c.transform(((t - a) / (b - a)).clamp(0.0, 1.0));
    double mix(double a, double b, double k) => a + (b - a) * k;
    if (_open) {
      final peak = w * .04;
      return (
        left: t < .38 ? mix(shut, peak, part(0, .38, Curves.easeOut)) : mix(peak, rest, part(.38, 1)),
        tilt: -.07 * part(0, .6),
        shift: tucked * (1 - part(0, .6)),
        over: t >= .38,
      );
    }
    return (
      left: t < .45 ? mix(rest, 0, part(0, .45)) : mix(0, shut, part(.45, 1)),
      tilt: -.07 * (1 - part(.45, 1)),
      shift: tucked * part(.2, 1),
      over: t < .45,
    );
  }

  void _dragEnd(double v) {
    if (_dx < -80 || v < -400) {
      widget.pc.next();
    } else if (_dx > 80 || v > 400) {
      widget.pc.previous();
    }
    _dragCancel();
  }

  void _dragCancel() => setState(() {
        _held = false;
        _dx = 0;
      });

  Widget _record(_Pair p, double d) {
    final ink = p.color;
    // Near-black paper with a trace of the cover's hue.
    final paper = HSLColor.fromColor(ink).withLightness(.025).toColor();
    final record = ValueListenableBuilder<double>(
      valueListenable: widget.angle,
      builder: (_, a, child) => Transform.rotate(angle: a, child: child),
      // Boundary: the label's rim text is not repainted on every spin frame.
      child: RepaintBoundary(child: Stack(alignment: Alignment.center, children: [
        Positioned.fill(child: p.disc),
        Container(
          width: d * .45,
          height: d * .45,
          decoration: BoxDecoration(shape: BoxShape.circle, color: paper, border: Border.all(color: ink, width: d * .004)),
          child: CustomPaint(
            painter: _Rim(ink),
            child: Padding(
              padding: EdgeInsets.all(d * .06),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(p.title,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink, fontSize: d * .032, fontWeight: FontWeight.bold)),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: d * .02),
                  child: CircleAvatar(radius: d * .01, backgroundColor: const Color(0xFFBDBDBD)),
                ),
                Text(p.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink, fontSize: d * .028)),
              ]),
            ),
          ),
        ),
      ])),
    );
    final shine = p.shine;
    if (shine == null) return record;
    return Stack(children: [
      Positioned.fill(child: record),
      Positioned.fill(child: IgnorePointer(child: Image(image: shine))),
    ]);
  }

  /// [tucked] 1 = record halfway behind the sleeve, 0 = fully out.
  /// [onTop] fades in the record above the sleeve (its resting place).
  Widget _pair(_Pair p, double w, double h, {double tucked = 0, double onTop = 1, bool live = false}) {
    final d = h * .78, side = h * .8;
    final pose = live ? _pose(w, h) : (left: w * .15, tilt: -.07, shift: 0.0, over: true);
    final out = w * .63 - d / 2 + pose.shift; // resting left edge
    final hidden = w * .15 + side - d / 2; // centered on the sleeve's right edge
    Widget record(double opacity) => Positioned(
          left: out + (hidden - out) * tucked,
          top: (h - d) / 2,
          width: d,
          height: d,
          child: Opacity(opacity: opacity, child: _record(p, d)),
        );
    Widget sleeve = Transform.rotate(
      angle: pose.tilt,
      child: DecoratedBox(
        decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 24)]),
        child: CoverImage(path: p.cover, cacheWidth: 1000),
      ),
    );
    if (live) {
      sleeve = GestureDetector(
        onTap: _toggleSleeve,
        onHorizontalDragStart: (_) => setState(() => _held = true),
        onHorizontalDragUpdate: (e) => setState(() => _dx += e.delta.dx),
        onHorizontalDragEnd: (e) => _dragEnd(e.primaryVelocity ?? 0),
        onHorizontalDragCancel: _dragCancel,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _held ? 0 : 250),
          curve: Curves.easeOut,
          transform: Matrix4.translationValues(_dx, 0, 0),
          child: sleeve,
        ),
      );
    }
    return Stack(children: [
      record(1),
      Positioned(key: const ValueKey('sleeve'), left: pose.left, top: h * .1, width: side, height: side, child: sleeve),
      // While the sleeve is dragged it slides OVER the record.
      if (!_held && pose.over && onTop > 0) IgnorePointer(child: Stack(children: [record(onTop)])),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final pc = widget.pc;
    return LayoutBuilder(builder: (context, box) {
      // The arm keeps the upright screen's proportions to the record (radius
      // 214, pivot 208 right and 161 up from its centre), so the same arm angle
      // lands on the same groove at any screen shape.
      final w = box.maxWidth, h = box.maxHeight, s = h * .39 / 214;
      Offset pivot() => Offset(w * .63 + _pose(w, h).shift + 208 * s, h * .5 - 161 * s);
      void up() {
        _down = null;
        if (_dragging) widget.onNeedleDrop();
        _dragging = false;
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (e) {
          final centre = Offset(w * .63 + _pose(w, h).shift, h * .5);
          if ((e.localPosition - centre).distance < h * .78 * .24) {
            widget.onLabel();
          } else {
            widget.onTap();
          }
        },
        onHorizontalDragEnd: (e) {
          final v = e.primaryVelocity ?? 0;
          if (v < -200) pc.next();
          if (v > 200) pc.previous();
        },
        child: Stack(children: [
          // The platform, under the record.
          AnimatedBuilder(
            animation: Listenable.merge([_slide, _change]),
            builder: (_, __) => Positioned(
              left: pivot().dx - 305 * s,
              top: pivot().dy - 117 * s,
              width: w,
              height: h,
              child: IgnorePointer(child: widget.arm(s, true)),
            ),
          ),
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _change,
              builder: (_, __) {
                final t = _change.value;
                double part(double a, double b) => Curves.easeInOut.transform(((t - a) / (b - a)).clamp(0.0, 1.0));
                final old = _old;
                if (t >= 1 || old == null) {
                  return AnimatedBuilder(animation: _slide, builder: (_, __) => _pair(_now, w, h, live: true));
                }
                final dir = _now.index < old.index ? 1.0 : -1.0; // previous goes right
                if (t < .35) {
                  return Transform.translate(offset: Offset(dir * w * part(0, .35), 0), child: _pair(old, w, h));
                }
                return Transform.translate(
                  offset: Offset(-dir * w * (1 - part(.35, .65)), 0),
                  child: _pair(_now, w, h, tucked: 1 - part(.65, .9), onTop: part(.9, 1)),
                );
              },
            ),
          ),
          AnimatedBuilder(
            animation: Listenable.merge([_slide, _change]),
            builder: (_, __) => Positioned(
              left: pivot().dx - 305 * s,
              top: pivot().dy - 117 * s,
              width: w,
              height: h,
              child: IgnorePointer(child: widget.arm(s)),
            ),
          ),
          // Grab area that follows the needle head.
          AnimatedBuilder(
            animation: Listenable.merge([widget.needle, _slide]),
            builder: (context, child) {
              final a = widget.needle.value;
              final head = pivot() + Offset(-sin(a), cos(a)) * (320 * s);
              return Positioned(left: head.dx - 44, top: head.dy - 44, width: 88, height: 88, child: child!);
            },
            // Eager: wins over the swipe-to-skip gesture underneath.
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: {
                EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                    EagerGestureRecognizer.new, (_) {}),
              },
              child: Listener(
                // No child of its own: without opaque it never gets the touch.
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => _down = e.position,
                onPointerMove: (e) {
                  if (_down == null) return;
                  if (!_dragging && (e.position - _down!).distance < 6) return;
                  _dragging = true;
                  final box = this.context.findRenderObject() as RenderBox;
                  widget.onNeedleDrag(box.globalToLocal(e.position) - pivot());
                },
                onPointerUp: (_) {
                  // Lifted without dragging = press on the needle: pause / play.
                  if (_down != null && !_dragging) widget.onCenter();
                  up();
                },
                onPointerCancel: (_) => up(),
              ),
            ),
          ),
        ]),
      );
    });
  }
}

/// Fine print around the rim of the paper label.
class _Rim extends CustomPainter {
  const _Rim(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(
        c,
        r * .94,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = ink.withOpacity(.5));
    const text = 'RESONANCE  •  33 1/3 RPM  •  STEREO  •  ALL RIGHTS RESERVED  •  ';
    canvas.save();
    canvas.translate(c.dx, c.dy);
    for (var i = 0; i < text.length; i++) {
      final tp = TextPainter(
        text: TextSpan(text: text[i], style: TextStyle(color: ink.withOpacity(.85), fontSize: r * .065)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(-tp.width / 2, -r * .9));
      tp.dispose();
      canvas.rotate(2 * pi / text.length);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Rim old) => old.ink != ink;
}
