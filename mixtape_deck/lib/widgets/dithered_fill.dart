import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'dithered_background.dart';

// Same stateless white-noise hash as the app background.
int _h32(int v) {
  v &= 0xFFFFFFFF;
  v ^= v >> 16;
  v = (v * 0x7feb352d) & 0xFFFFFFFF;
  v ^= v >> 15;
  v = (v * 0x846ca68b) & 0xFFFFFFFF;
  v ^= v >> 16;
  return v;
}

int _clamp8(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

/// Triangular noise in (-0.5, 1.5) (includes the +0.5 rounding offset).
double _noise(int n) {
  final hv = _h32(n * 2654435761 + 0x9E3779B9);
  final u1 = (hv & 0xFFFF) / 65536.0;
  final u2 = (hv >> 16) / 65536.0;
  return u1 + u2 - 0.5;
}

/// Glow of a tape page: the cover color at the top easing down into the app
/// background. args = [w, h, screenH, deepColor(ARGB)]
///
/// The glow starts at the very top of the screen, so every pixel is blended
/// with the real background grey of the same screen row. The result is fully
/// opaque and computed in floating point, then rounded with dither: the
/// 8-bit steps turn into invisible grain instead of visible bands.
/// The fade uses a cosine curve (zero slope at both ends), so there is no
/// "edge" where the glow starts or ends either.
Uint8List makeDitheredGlow(List<int> args) {
  final w = args[0], h = args[1], screenH = args[2], c = args[3];
  final dr = ((c >> 16) & 0xFF).toDouble();
  final dg = ((c >> 8) & 0xFF).toDouble();
  final db = (c & 0xFF).toDouble();
  final out = Uint8List(w * h * 4);
  var i = 0, n = 0;
  for (var y = 0; y < h; y++) {
    final x = h <= 1 ? 0.0 : y / (h - 1);
    final a = 0.5 * (1 + math.cos(math.pi * x));
    final t = screenH <= 1 ? 0.0 : y / (screenH - 1);
    final grey = backgroundGreyAt(t);
    final bgB = grey + backgroundBlueBoostAt(t);
    final r = grey + (dr - grey) * a;
    final g = grey + (dg - grey) * a;
    final b = bgB + (db - bgB) * a;
    for (var px = 0; px < w; px++) {
      final d = _noise(n++);
      out[i++] = r <= 0.0 ? 0 : _clamp8((r + d).floor());
      out[i++] = g <= 0.0 ? 0 : _clamp8((g + d).floor());
      out[i++] = b <= 0.0 ? 0 : _clamp8((b + d).floor());
      out[i++] = 255;
    }
  }
  return out;
}

/// Diagonal two-color background (top-left -> bottom-right), dithered.
/// args = [w, h, colorA(ARGB), colorB(ARGB)]
Uint8List makeDitheredDiagonal(List<int> args) {
  final w = args[0], h = args[1], ca = args[2], cb = args[3];
  final ar = ((ca >> 16) & 0xFF).toDouble(), ag = ((ca >> 8) & 0xFF).toDouble(), ab = (ca & 0xFF).toDouble();
  final br = ((cb >> 16) & 0xFF).toDouble(), bg = ((cb >> 8) & 0xFF).toDouble(), bb = (cb & 0xFF).toDouble();
  final out = Uint8List(w * h * 4);
  final denom = (w * w + h * h).toDouble();
  var i = 0, n = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      // same projection a LinearGradient topLeft -> bottomRight uses
      final t = (x * w + y * h) / denom;
      final d = _noise(n++);
      out[i++] = _clamp8((ar + (br - ar) * t + d).floor());
      out[i++] = _clamp8((ag + (bg - ag) * t + d).floor());
      out[i++] = _clamp8((ab + (bb - ab) * t + d).floor());
      out[i++] = 255;
    }
  }
  return out;
}

enum _FillKind { glow, diagonal }

/// Band-free gradient fills made from dithered pixels (see above).
/// - [DitheredFill.glow]: cover color fading down into the app background.
///   Put it at the very top of the screen.
/// - [DitheredFill.diagonal]: smooth diagonal gradient filling its box (use
///   it full screen).
class DitheredFill extends StatefulWidget {
  const DitheredFill.glow({super.key, required this.color, this.height = 560})
      : kind = _FillKind.glow,
        color2 = null;

  const DitheredFill.diagonal({super.key, required this.color, required Color to})
      : kind = _FillKind.diagonal,
        color2 = to,
        height = 0;

  final _FillKind kind;
  final Color color;
  final Color? color2;
  final double height;

  @override
  State<DitheredFill> createState() => _DitheredFillState();
}

class _DitheredFillState extends State<DitheredFill> {
  Widget? _layer;
  String _key = '';
  int _gen = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _request();
  }

  @override
  void didUpdateWidget(covariant DitheredFill old) {
    super.didUpdateWidget(old);
    _request();
  }

  @override
  void dispose() {
    _gen++; // a result that arrives later is thrown away
    super.dispose();
  }

  Future<void> _request() async {
    final mq = MediaQuery.of(context);
    final dpr = mq.devicePixelRatio;
    final w = (mq.size.width * dpr).round();
    final screenH = (mq.size.height * dpr).round();
    final h = widget.kind == _FillKind.glow ? (widget.height * dpr).round() : screenH;
    if (w <= 0 || h <= 0) return;
    final k = '${widget.kind.index}|$w|$h|$screenH|${widget.color.value}|${widget.color2?.value}';
    if (k == _key) return;
    _key = k;
    final gen = ++_gen;
    try {
      final bytes = widget.kind == _FillKind.glow
          ? await compute(makeDitheredGlow, <int>[w, h, screenH, widget.color.value])
          : await compute(makeDitheredDiagonal,
              <int>[w, h, widget.color.value, widget.color2!.value]);
      final c = Completer<ui.Image>();
      ui.decodeImageFromPixels(bytes, w, h, ui.PixelFormat.rgba8888, c.complete);
      final img = await c.future;
      if (!mounted || gen != _gen) {
        img.dispose();
        return;
      }
      setState(() => _layer = _ImageLayer(key: ValueKey(k), image: img));
    } catch (_) {
      // keep the plain gradient
    }
  }

  // Shown for the brief moment before the dithered image is ready.
  Widget _fallback() {
    if (widget.kind == _FillKind.diagonal) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [widget.color, widget.color2!],
          ),
        ),
      );
    }
    final cs = <Color>[];
    final st = <double>[];
    for (var k = 0; k <= 24; k++) {
      final x = k / 24;
      final a = 0.5 * (1 + math.cos(math.pi * x));
      cs.add(widget.color.withAlpha((a * 255).round()));
      st.add(x);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: cs,
          stops: st,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = Stack(
      fit: StackFit.expand,
      children: [
        if (_layer == null) _fallback(),
        if (_layer != null)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 450),
            layoutBuilder: (cur, prev) => Stack(
              fit: StackFit.expand,
              children: [...prev, if (cur != null) cur],
            ),
            child: _layer,
          ),
      ],
    );
    if (widget.kind == _FillKind.glow) {
      return SizedBox(height: widget.height, width: double.infinity, child: body);
    }
    return body;
  }
}

/// Owns one decoded image and disposes it when it leaves the screen.
class _ImageLayer extends StatefulWidget {
  const _ImageLayer({super.key, required this.image});

  final ui.Image image;

  @override
  State<_ImageLayer> createState() => _ImageLayerState();
}

class _ImageLayerState extends State<_ImageLayer> {
  @override
  void dispose() {
    widget.image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawImage(
        image: widget.image,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.none,
      );
}
