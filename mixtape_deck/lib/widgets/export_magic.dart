/// Export "stardust": the artwork burns away into grains of its own colours,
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
const int _g = 48, _n = _g * _g;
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
      _s.pixels = bytes;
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
    _s.sprite.dispose();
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

/// One soft point of light, stamped thousands of times.
ui.Image _makeSprite() {
  final rec = ui.PictureRecorder();
  const c = Offset(16, 16);
  Canvas(rec).drawCircle(
      c,
      16,
      Paint()
        ..shader = ui.Gradient.radial(c, 16, const [
          Color(0xFFFFFFFF),
          Color(0xCCFFFFFF),
          Color(0x00FFFFFF)
        ], const [
          0,
          0.3,
          1
        ]));
  return rec.endRecording().toImageSync(32, 32);
}

class _Scene {
  double t = 0, progress = 0, finished = -1;
  Offset center = Offset.zero;
  Rect home = Rect.zero;
  Rect? from;
  Color accent = Colors.blue;
  ui.Image? image;
  ByteData? pixels;
  final sprite = _makeSprite();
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
    _grains(canvas, t);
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

  /// Artwork grains: galaxy, implosion, burst, progress ring, tick.
  void _grains(Canvas canvas, double t) {
    if (t < 0.9) return;
    final xf = Float32List(_n * 4), src = Float32List(_n * 4);
    final col = Int32List(_n);
    final px = s.pixels, img = s.image, c = s.center, home = s.home;
    final accent = s.accent;
    final ar = accent.r * 255, ag = accent.g * 255, ab = accent.b * 255;
    final crush = Curves.easeInCubic.transform(_span(t, 2.75, 3.5));
    for (var i = 0; i < _n; i++) {
      final gx = i % _g, gy = i ~/ _g;
      final h1 = _hash(i, 0.6180339), h2 = _hash(i, 0.7548776);
      final h3 = _hash(i, 0.5698402);
      final leave = 0.9 + 1.4 * gy / _g + h3 * 0.08;
      if (t < leave) continue;

      var red = ar, green = ag, blue = ab;
      if (px != null && img != null) {
        final d = math.min(img.width, img.height);
        final x = (img.width - d) ~/ 2 + (gx + 0.5) * d ~/ _g;
        final y = (img.height - d) ~/ 2 + (gy + 0.5) * d ~/ _g;
        final o = (y * img.width + x) * 4;
        red = px.getUint8(o).toDouble();
        green = px.getUint8(o + 1).toDouble();
        blue = px.getUint8(o + 2).toDouble();
        // dark pixels would vanish on black: tint them with the accent
        final dim = 1 - _span(math.max(red, math.max(green, blue)), 40, 150);
        red += (ar - red) * dim;
        green += (ag - green) * dim;
        blue += (ab - blue) * dim;
      }

      // three spiral arms on a tilted disc
      final rad = 18 + h1 * h1 * 165;
      final a = (i % 3) * 2.094 +
          rad * 0.028 +
          h2 * 0.7 +
          t * (1.3 + 60 / (rad + 30)) +
          crush * 5;
      final depth = math.sin(a);
      var pos = c +
          Offset(math.cos(a) * rad, depth * rad * 0.42 + (h3 - 0.5) * 14) *
              (1 - crush);
      final join = _ease(_span(t, leave, leave + 0.9));
      final start = home.topLeft +
          Offset((gx + 0.5) / _g * home.width, (gy + 0.5) / _g * home.height);
      pos = Offset.lerp(start, pos, join)! +
          Offset(0, -55 * math.sin(math.pi * join) * h2);
      var scale = (0.2 + h3 * 0.12) * (1 + depth * 0.35 * join);
      var alpha = 0.85;

      final u = h2; // this grain's place along the ring
      if (t > 3.5) {
        final out = Curves.easeOutExpo.transform(_span(t, 3.5, 3.5 + 0.8));
        final lit = u <= s.progress && t > _intro;
        final head = lit ? 1 - _span(s.progress - u, 0, 0.06) : 0.0;
        final wob = math.sin(t * 2 + i) * 1.5;
        final ringAt = _polar(c, _ringR + (h1 - 0.5) * (12 + head * 16) + wob,
            _a0 + _full * u + (1 - out) * 2.5);
        final over = math.sin(math.pi * out) * 130 * h3;
        pos = Offset.lerp(c, ringAt, out)! +
            _polar(Offset.zero, over, _a0 + _full * u);
        scale = lit ? 0.22 + head * 0.22 : 0.14;
        alpha = lit ? 0.8 : 0.22;
        red += (ar - red) * (lit ? 0.55 : 1);
        green += (ag - green) * (lit ? 0.55 : 1);
        blue += (ab - blue) * (lit ? 0.55 : 1);
        red += (255 - red) * head;
        green += (255 - green) * head;
        blue += (255 - blue) * head;

        // half of the grains leave the ring and write the tick
        if (s.finished >= 0 && i.isEven) {
          final k = _ease(_span(t - s.finished, u * 0.45, u * 0.45 + 0.55));
          final tick = u < 0.36
              ? Offset.lerp(const Offset(-30, 2), const Offset(-9, 22), u / 0.36)!
              : Offset.lerp(const Offset(-9, 22), const Offset(31, -19),
                  (u - 0.36) / 0.64)!;
          pos = Offset.lerp(
              pos, c + tick + Offset(h1 - 0.5, h3 - 0.5) * 6, k)!;
          red += (255 - red) * k;
          green += (255 - green) * k;
          blue += (255 - blue) * k;
          alpha += (0.45 - alpha) * k;
        }
      }
      xf[i * 4] = scale;
      xf[i * 4 + 2] = pos.dx - 16 * scale;
      xf[i * 4 + 3] = pos.dy - 16 * scale;
      src[i * 4 + 2] = 32;
      src[i * 4 + 3] = 32;
      col[i] = ((alpha * 255).round() << 24) |
          (red.round() << 16) |
          (green.round() << 8) |
          blue.round();
    }
    canvas.drawRawAtlas(s.sprite, xf, src, col, BlendMode.modulate, null,
        Paint()..blendMode = BlendMode.plus);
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
