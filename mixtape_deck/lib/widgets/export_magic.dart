/// Export "silk": the artwork unravels into ribbons of its own colours,
/// song names dive in as ribbons of light, the galaxy implodes, bursts into the
/// progress ring and finally writes the tick.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../theme.dart';

const double _intro = 4.3, _ringR = 78;
const int _strands = 18;
const double _gap = 18 * math.pi / 180;
const double _a0 = -math.pi / 2 + _gap, _full = 2 * math.pi - 2 * _gap;

Rect? coverRect(BuildContext? c) {
  if (c == null || !c.mounted) return null;
  final box = c.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  final r = box.localToGlobal(Offset.zero) & box.size;
  return (Offset.zero & MediaQuery.sizeOf(c)).contains(r.center) ? r : null;
}

class ExportMagic {
  ExportMagic._(this.total);
  final int total;
  final done = ValueNotifier<int>(0);
  final saved = ValueNotifier<String?>(null);
  final _ready = Completer<void>();
  late final Route<void> _route;
  late final NavigatorState _nav;

  Future<void> get ready => _ready.future;

  static ExportMagic show(BuildContext context,
      {required String name,
      required List<String> songs,
      required ImageProvider cover,
      Rect? from}) {
    final job = ExportMagic._(songs.length);
    job._nav = Navigator.of(context, rootNavigator: true);
    job._route = PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: const Duration(milliseconds: 450),
      pageBuilder: (_, __, ___) => _Stage(job, name, songs, cover, from),
      transitionsBuilder: (_, a, __, child) =>
          FadeTransition(opacity: a, child: child),
    );
    job._nav.push(job._route);
    return job;
  }

  Future<void> close([String? message]) async {
    if (message != null) {
      saved.value = message;
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
    if (!_route.isActive) return;
    _route.isCurrent ? _nav.pop() : _nav.removeRoute(_route);
  }
}

class _Stage extends StatefulWidget {
  const _Stage(this.job, this.name, this.songs, this.cover, this.from);
  final ExportMagic job;
  final String name;
  final List<String> songs;
  final ImageProvider cover;
  final Rect? from;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final ImageStreamListener _listener;
  late final ImageStream _stream;
  final _s = _Scene();
  final _frame = ValueNotifier<int>(0);
  double _last = 0;
  int _eaten = 0;

  @override
  void initState() {
    super.initState();
    final extra = widget.songs.length - 7;
    for (final name in [
      ...widget.songs.take(7),
      if (extra > 0) '+ $extra more'
    ]) {
      _s.titles.add(TextPainter(
        text: TextSpan(
            text: name,
            style: const TextStyle(
                fontFamily: kPoppins, fontSize: 14, color: Colors.white)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 260));
    }
    _listener = ImageStreamListener((info, _) async {
      final img = info.image.clone();
      info.dispose();
      final bytes = await img.toByteData();
      if (!mounted) return img.dispose();
      _s.image?.dispose();
      _s.image = img;
      if (bytes != null) _s.palette = _paletteOf(bytes);
    }, onError: (_, __) {});
    _stream = ResizeImage(widget.cover, width: 600)
        .resolve(ImageConfiguration.empty)
      ..addListener(_listener);
    _ticker = createTicker(_tick)..start();
  }

  void _tick(Duration elapsed) {
    final now = elapsed.inMicroseconds / 1e6;
    final dt = math.min(now - _last, 0.05);
    _last = now;
    if (_s.image == null && now < 1) return; // wait briefly for the artwork
    final before = _s.t;
    final t = _s.t += dt;
    if (_eaten < _s.titles.length && t > 1.85 + _eaten * 0.17) {
      _eaten++;
      HapticFeedback.selectionClick();
    }
    if (before < 3.5 && t >= 3.5) HapticFeedback.heavyImpact();
    final job = widget.job;
    if (t > _intro) {
      _s.progress = math.min(
          job.done.value / math.max(1, job.total), _s.progress + dt / 1.4);
      if (_s.progress >= 1) {
        if (_s.finished < 0) {
          _s.finished = t;
          HapticFeedback.mediumImpact();
        }
        if (t - _s.finished > 1.3 && !job._ready.isCompleted) {
          job._ready.complete();
        }
      }
    }
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _stream.removeListener(_listener);
    _s.image?.dispose();
    for (final p in _s.titles) {
      p.dispose();
    }
    _frame.dispose();
    if (!widget.job._ready.isCompleted) widget.job._ready.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final side = math.min(280.0, size.width * 0.7);
    _s
      ..accent = kOrange
      ..center = Offset(size.width / 2, size.height * 0.4)
      ..home = Rect.fromCircle(
          center: Offset(size.width / 2, size.height * 0.33), radius: side / 2)
      ..from = widget.from;
    return PopScope(
      canPop: false,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(fit: StackFit.expand, children: [
          const AbsorbPointer(child: SizedBox.expand()),
          RepaintBoundary(child: CustomPaint(painter: _Painter(_s, _frame))),
          Positioned(
            left: 24,
            right: 24,
            top: _s.center.dy + _ringR + 44,
            child: ListenableBuilder(
              listenable: Listenable.merge([_frame, widget.job.saved]),
              builder: (_, __) {
                final total = widget.job.total;
                return Opacity(
                  opacity: _span(_s.t, _intro - 0.4, _intro + 0.2),
                  child: Column(children: [
                    Text(
                      widget.job.saved.value ??
                          (_s.finished >= 0
                              ? 'Ready to save'
                              : 'Exporting ${widget.name}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontFamily: kPoppins,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white),
                    ),
                    Text(
                        '${(_s.progress * total).floor()} of $total ${total == 1 ? 'song' : 'songs'}',
                        style: const TextStyle(
                            fontFamily: kPoppins,
                            fontSize: 13,
                            color: kMuted)),
                  ]),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

/// The most vivid, clearly different colours of the artwork.
List<Color> _paletteOf(ByteData px) {
  final found = <HSVColor>[];
  final step = math.max(1, px.lengthInBytes ~/ 4 ~/ 600);
  for (var i = 0; i < px.lengthInBytes ~/ 4; i += step) {
    final c = HSVColor.fromColor(Color.fromARGB(255, px.getUint8(i * 4),
        px.getUint8(i * 4 + 1), px.getUint8(i * 4 + 2)));
    if (c.saturation > 0.3 && c.value > 0.3) found.add(c);
  }
  found.sort((a, b) =>
      (b.saturation * b.value).compareTo(a.saturation * a.value));
  final out = <HSVColor>[];
  for (final c in found) {
    if (out.every((o) => (o.hue - c.hue).abs() > 28)) out.add(c);
    if (out.length == 4) break;
  }
  return [for (final c in out) c.withValue(1).toColor()];
}

class _Scene {
  double t = 0, progress = 0, finished = -1;
  Offset center = Offset.zero;
  Rect home = Rect.zero;
  Rect? from;
  Color accent = Colors.blue;
  ui.Image? image;
  List<Color> palette = const [];
  final titles = <TextPainter>[];
}

double _span(double t, double a, double b) =>
    ((t - a) / (b - a)).clamp(0.0, 1.0).toDouble();
double _ease(double v) => Curves.easeInOutCubic.transform(v);
double _hash(int i, double k) => (i * k) % 1;
Offset _polar(Offset c, double r, double a) =>
    c + Offset(math.cos(a), math.sin(a)) * r;

class _Painter extends CustomPainter {
  _Painter(this.s, Listenable repaint) : super(repaint: repaint);
  final _Scene s;

  @override
  void paint(Canvas canvas, Size size) {
    final t = s.t, c = s.center;
    canvas.drawColor(
        Colors.black.withValues(alpha: _span(t, 0, 0.6)), BlendMode.srcOver);
    final breath = _span(t, 0.3, 1.5) * (0.85 + 0.15 * math.sin(t * 2.2));
    canvas.drawCircle(
        c,
        260,
        Paint()
          ..shader = ui.Gradient.radial(c, 260, [
            s.accent.withValues(alpha: 0.22 * breath),
            s.accent.withValues(alpha: 0)
          ]));
    _cover(canvas, t);
    _songs(canvas, t);
    _silk(canvas, t);
    _flash(canvas, size, t);
    if (t > _intro - 0.3 && s.finished < 0) _percent(canvas, t);
  }

  /// Lifts in 3D, catches the light, then burns away from the top down.
  void _cover(Canvas canvas, double t) {
    final img = s.image;
    final burn = _span(t, 0.9, 2.3);
    if (img == null || burn >= 1) return;
    final lift = _ease(_span(t, 0, 0.8));
    final r = Rect.lerp(s.from ?? s.home.deflate(30), s.home, lift)!;
    final swing = math.sin(math.pi * _span(t, 0, 0.9));
    final m = Matrix4.identity()
      ..setEntry(3, 2, 0.0014)
      ..rotateX(-0.28 * swing)
      ..rotateY(0.38 * swing);
    canvas.save();
    canvas.translate(r.center.dx, r.center.dy);
    canvas.transform(m.storage);
    canvas.translate(-r.center.dx, -r.center.dy);
    final edge = r.top + r.height * burn;
    canvas.clipRect(Rect.fromLTRB(r.left, edge, r.right, r.bottom));
    canvas.clipRRect(RRect.fromRectAndRadius(r, const Radius.circular(14)));
    final d = math.min(img.width, img.height).toDouble();
    canvas.drawImageRect(
        img,
        Rect.fromLTWH((img.width - d) / 2, (img.height - d) / 2, d, d),
        r,
        Paint()..filterQuality = FilterQuality.medium);
    final x = r.left - r.width + r.width * 3 * _span(t, 0.25, 1.0);
    canvas.drawRect(
        r,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(
              Offset(x, r.top), Offset(x + 90, r.top + 50), const [
            Color(0x00FFFFFF),
            Color(0x55FFFFFF),
            Color(0x00FFFFFF)
          ], const [
            0,
            0.5,
            1
          ]));
    if (burn > 0) {
      canvas.drawRect(
          Rect.fromLTWH(r.left, edge - 2, r.width, 14),
          Paint()
            ..color = Colors.white
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    }
    canvas.restore();
  }

  /// The track list appears, then each name is pulled in on its own ribbon.
  void _songs(Canvas canvas, double t) {
    for (var i = 0; i < s.titles.length; i++) {
      final go = 1.15 + i * 0.17;
      final u = _span(t, go, go + 0.85);
      if (u >= 1) continue;
      final tp = s.titles[i];
      final from = Offset(s.center.dx, s.home.bottom + 34 + i * 27);
      final side = i.isEven ? 1.0 : -1.0;
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..cubicTo(from.dx + side * 210, from.dy - 20, s.center.dx + side * 150,
            s.center.dy - 190, s.center.dx, s.center.dy);
      final m = path.computeMetrics().first;
      final e = Curves.easeInCubic.transform(u);
      if (u > 0) {
        final tail = m.extractPath(
            m.length * math.max(0, e - 0.3), m.length * e);
        final line = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..blendMode = BlendMode.plus
          ..strokeWidth = 7
          ..color = s.accent.withValues(alpha: 0.7)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
        canvas.drawPath(tail, line);
        canvas.drawPath(
            tail,
            line
              ..maskFilter = null
              ..strokeWidth = 1.3
              ..color = Colors.white.withValues(alpha: 0.9));
      }
      final at = m.getTangentForOffset(m.length * e)!.position;
      final alpha = _span(t, 0.4 + i * 0.06, 0.8 + i * 0.06) *
          (1 - _span(u, 0.25, 0.75));
      if (alpha <= 0) continue;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.scale(1 + e * 0.5, 1 - e * 0.9);
      canvas.saveLayer(
          null, Paint()..color = Colors.white.withValues(alpha: alpha));
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
      canvas.restore();
    }
  }

  /// A smooth ribbon of light: soft transparent edges, bright middle.
  void _ribbon(Canvas canvas, List<Offset> pts, Color color, double alpha,
      double Function(double f) width) {
    if (alpha <= 0.01) return;
    final left = <Offset>[], right = <Offset>[];
    final edge = <Color>[], mid = <Color>[];
    final n = pts.length;
    for (var i = 0; i < n; i++) {
      final f = i / (n - 1);
      final d = pts[math.min(i + 1, n - 1)] - pts[math.max(i - 1, 0)];
      final len = d.distance;
      final side =
          len < 0.001 ? Offset.zero : Offset(-d.dy, d.dx) / len * width(f);
      final core = Color.lerp(color, Colors.white, 0.35 * (1 - f))!
          .withValues(alpha: alpha);
      for (final (list, at) in [(left, side), (right, -side)]) {
        list
          ..add(pts[i] + at)
          ..add(pts[i]);
      }
      edge.add(color.withValues(alpha: 0));
      mid.add(core);
    }
    final colors = [
      for (var i = 0; i < n; i++) ...[edge[i], mid[i]]
    ];
    final paint = Paint()..blendMode = BlendMode.screen;
    for (final half in [left, right]) {
      final v = ui.Vertices(ui.VertexMode.triangleStrip, half, colors: colors);
      canvas.drawVertices(v, BlendMode.dst, paint);
      v.dispose();
    }
  }

  Color _tone(int i) {
    final p = s.palette;
    // the app colour leads, the artwork colours weave through it
    return p.isEmpty || i % 3 == 0 ? s.accent : p[i % p.length];
  }

  /// Ribbons unravel from the cover, orbit, implode, then braid into the ring.
  void _silk(Canvas canvas, double t) {
    if (t < 0.9) return;
    final c = s.center, home = s.home;
    final crush = Curves.easeInCubic.transform(_span(t, 2.75, 3.5));
    if (t < 3.5) {
      for (var i = 0; i < _strands; i++) {
        final h = _hash(i + 1, 0.6180339);
        final leave = 0.9 + 1.2 * i / _strands;
        if (t < leave) continue;
        final rad = (55 + 105 * h) * (1 - crush);
        final tilt = -0.5 + _hash(i + 1, 0.7548776);
        final start = Offset(home.left + home.width * h,
            home.top + home.height * _span(leave, 0.9, 2.3));
        // every point of the tail is where the head was a moment ago
        final pts = List.generate(40, (k) {
          final then = math.max(leave, t - k * 0.016);
          final a = i * 2.39996 + then * (2.6 + 1.8 * (1 - h)) + crush * 5;
          final flat = Offset(math.cos(a) * rad, math.sin(a) * rad * 0.36);
          final orbit = c +
              Offset(
                  flat.dx * math.cos(tilt) - flat.dy * math.sin(tilt),
                  flat.dx * math.sin(tilt) + flat.dy * math.cos(tilt));
          return Offset.lerp(start, orbit, _ease(_span(then, leave, leave + 1)))!;
        });
        _ribbon(canvas, pts, _tone(i), 0.8 * _span(t, leave, leave + 0.3),
            (f) => (3 + 6 * h) * (1 - f));
      }
      return;
    }

    final out = Curves.easeOutExpo.transform(_span(t, 3.5, 4.3));
    final r = _ringR * out;
    final rect = Rect.fromCircle(center: c, radius: r);
    final done = s.finished < 0 ? 0.0 : _ease(_span(t - s.finished, 0, 0.7));
    Paint line(double w, Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w
      ..color = color;

    // glass track waiting to be filled
    canvas.drawArc(rect, _a0, _full * out, false,
        line(13, s.accent.withValues(alpha: 0.11)));
    canvas.drawArc(rect, _a0, _full * out, false,
        line(1, Colors.white.withValues(alpha: 0.14)));

    // during the burst the whole circle is light, then it shows progress
    final filled = t < _intro ? 1 - _ease(_span(t, 3.9, _intro)) : s.progress;
    final sweep = _full * filled;
    if (filled > 0.004) {
      canvas.drawArc(
          rect,
          _a0,
          sweep,
          false,
          line(12, s.accent.withValues(alpha: 0.55))
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
      for (var k = 0; k < 6; k++) {
        final pts = List.generate(120, (j) {
          final a = _a0 + sweep * (1 - j / 119);
          final wave = math.sin(a * (3 + k % 3) + t * (1.6 + k * 0.3) + k * 1.05);
          return _polar(c, r + wave * (7.5 - 5.5 * done), a);
        });
        _ribbon(canvas, pts, _tone(k), 0.75,
            (f) => (2.2 + k % 3) * math.min(1, math.min(f * 14, (1 - f) * 9)));
      }
    }

    // a small bright pearl with a lens flare leads the way
    if (s.finished < 0 && t > _intro && filled > 0.004) {
      final at = _polar(c, r, _a0 + sweep);
      canvas.drawCircle(
          at,
          18,
          Paint()
            ..shader = ui.Gradient.radial(at, 18, [
              Colors.white,
              s.accent.withValues(alpha: 0.55),
              s.accent.withValues(alpha: 0)
            ], const [
              0.12,
              0.4,
              1
            ]));
      final glint = 17 + 4 * math.sin(t * 5);
      for (final d in [Offset(glint, 0), Offset(0, glint)]) {
        _ribbon(canvas, [at - d, at, at + d], Colors.white, 0.8,
            (f) => f == 0.5 ? 1.2 : 0);
      }
    }

    // the same silk signs the tick
    if (s.finished >= 0) {
      final path = Path()
        ..moveTo(c.dx - 28, c.dy + 2)
        ..lineTo(c.dx - 8, c.dy + 21)
        ..lineTo(c.dx + 29, c.dy - 18);
      final m = path.computeMetrics().first;
      final grow = _ease(_span(t - s.finished, 0.15, 0.75));
      if (grow > 0) {
        final pts = List.generate(48,
            (j) => m.getTangentForOffset(m.length * grow * j / 47)!.position);
        double taper(double f) => math.min(1, math.min(f * 8, (1 - f) * 8));
        _ribbon(canvas, pts, s.accent, 0.9, (f) => 13 * taper(f));
        _ribbon(canvas, pts, Colors.white, 1, (f) => 6 * taper(f));
      }
    }
  }

  /// The collapsing star, its burst, and the wave when the export completes.
  void _flash(Canvas canvas, Size size, double t) {
    final c = s.center;
    final charge = _span(t, 2.9, 3.5) * (1 - _span(t, 3.5, 4.0));
    if (charge > 0) {
      final paint = Paint()
        ..blendMode = BlendMode.plus
        ..color = Colors.white.withValues(alpha: charge)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14);
      canvas.drawCircle(c, 4 + 24 * charge, paint);
      // thin lens streak across the screen
      canvas.drawOval(
          Rect.fromCenter(
              center: c, width: size.width * 1.5 * charge, height: 5),
          paint..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    }
    for (final since in [t - 3.5, if (s.finished >= 0) t - s.finished - 0.7]) {
      final w = _span(since, 0, 0.9);
      if (since < 0 || w >= 1) continue;
      canvas.drawCircle(
          c,
          20 + 280 * Curves.easeOutCubic.transform(w),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1 + 10 * (1 - w)
            ..color = s.accent.withValues(alpha: (1 - w) * 0.8)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    }
  }

  void _percent(Canvas canvas, double t) {
    final tp = TextPainter(
      text: TextSpan(
          text: '${(s.progress * 100).round()}%',
          style: TextStyle(
              fontFamily: kPoppins,
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: Colors.white
                  .withValues(alpha: _span(t, _intro - 0.3, _intro)))),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, s.center - Offset(tp.width / 2, tp.height / 2));
    tp.dispose();
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}
