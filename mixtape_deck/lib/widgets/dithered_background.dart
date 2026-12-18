import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Grey level (0..255, as a double) of the app background at vertical
/// position [t] (0 = top, 1 = bottom): soft grey at the top easing into pure
/// black.
///
/// The curve is a raised cosine, so its slope is zero at the top AND where it
/// reaches black. The fade is also spread over most of the screen height and
/// the top grey is kept gentle, so there is no visible "edge" anywhere (the old
/// Tape Eater gradient was steep and showed lines). The pixels are rounded
/// with dither in [makeDitheredGradient], so the 8-bit steps become fine
/// invisible grain instead of bands.
const double _kTopGrey = 34.0;
const double _kFadeEnd = 0.92; // black is reached at 92% of the height

double backgroundGreyAt(double t) {
  final x = (t / _kFadeEnd).clamp(0.0, 1.0).toDouble();
  return _kTopGrey * 0.5 * (1 + math.cos(math.pi * x));
}

/// Extra blue (in grey levels) at the top, easing out with the same curve.
double _blueBoostAt(double t) {
  final x = (t / _kFadeEnd).clamp(0.0, 1.0).toDouble();
  return 1.5 * 0.5 * (1 + math.cos(math.pi * x));
}

/// Public wrapper (used by the dithered glow so it blends into the background).
double backgroundBlueBoostAt(double t) => _blueBoostAt(t);

// Well-mixed 32-bit integer hash (lowbias32). Gives stateless white noise.
int _hash32(int v) {
  v &= 0xFFFFFFFF;
  v ^= v >> 16;
  v = (v * 0x7feb352d) & 0xFFFFFFFF;
  v ^= v >> 15;
  v = (v * 0x846ca68b) & 0xFFFFFFFF;
  v ^= v >> 16;
  return v;
}

/// Builds the top-to-bottom grey -> black gradient as raw RGBA pixels.
///
/// The gradient is computed in floating point and only rounded to 8 bit at the
/// very end, after adding TPDF dither (triangular noise, +-1 level). That makes
/// the rounding error independent of the picture, so the 8-bit steps turn into
/// fine invisible grain instead of bands.
Uint8List makeDitheredGradient(List<int> args) {
  final w = args[0];
  final h = args[1];
  final out = Uint8List(w * h * 4);

  var i = 0;
  var n = 0;
  for (var y = 0; y < h; y++) {
    final t = h <= 1 ? 0.0 : y / (h - 1);
    final grey = backgroundGreyAt(t);
    final blue = grey + _blueBoostAt(t);
    for (var x = 0; x < w; x++) {
      final hv = _hash32(n++ * 2654435761 + 0x9E3779B9);
      final u1 = (hv & 0xFFFF) / 65536.0;
      final u2 = (hv >> 16) / 65536.0;
      final d = u1 + u2 - 0.5; // triangular noise in (-0.5, 1.5) incl. the +0.5 rounding offset
      // pure black stays pure black (no grain)
      final r = grey <= 0 ? 0 : (grey + d).floor();
      final b = blue <= 0 ? 0 : (blue + d).floor();
      out[i++] = r < 0 ? 0 : (r > 255 ? 255 : r);
      out[i++] = r < 0 ? 0 : (r > 255 ? 255 : r);
      out[i++] = b < 0 ? 0 : (b > 255 ? 255 : b);
      out[i++] = 255;
    }
  }
  return out;
}

/// Builds the gradient once and shares it with every screen, so opening a tape
/// or playlist never shows an un-dithered gradient while a new one is made.
class DitheredGradientCache {
  DitheredGradientCache._();

  static ui.Image? _image;
  static Future<ui.Image>? _pending;
  static int _w = 0;
  static int _h = 0;

  // A cached image that is a few pixels off is reused as is (nearest-neighbour
  // stretching of fine noise is invisible); anything bigger is rebuilt.
  static bool _fits(int w, int h) =>
      _w > 0 && (w - _w).abs() <= _w * 0.05 && (h - _h).abs() <= _h * 0.05;

  /// A handle the caller must dispose, or null if nothing is ready yet.
  static ui.Image? takeReady(int w, int h) {
    final img = _image;
    if (img == null || !_fits(w, h)) return null;
    return img.clone();
  }

  /// Starts (or joins) building the gradient for [w] x [h] pixels.
  static Future<ui.Image> ensure(int w, int h) {
    if (_image != null && _fits(w, h)) return Future.value(_image!);
    if (_pending != null && _fits(w, h)) return _pending!;
    _w = w;
    _h = h;
    final f = _build(w, h);
    _pending = f;
    return f;
  }

  static Future<ui.Image> _build(int w, int h) async {
    final bytes = await compute(makeDitheredGradient, <int>[w, h]);
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(bytes, w, h, ui.PixelFormat.rgba8888, c.complete);
    final img = await c.future;
    // Only keep it if nobody asked for another size in the meantime.
    if (_w == w && _h == h) {
      final old = _image;
      _image = img;
      _pending = null;
      old?.dispose();
    }
    return img;
  }

  /// Call from main() so the gradient is ready before the first frame.
  static void precache() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final s = views.first.physicalSize;
    final w = s.width.round();
    final h = s.height.round();
    if (w <= 0 || h <= 0) return;
    unawaited(ensure(w, h).then((_) {}, onError: (_) {}));
  }
}

/// Full-screen smooth gradient background with [child] on top.
class DitheredBackground extends StatefulWidget {
  const DitheredBackground({super.key, required this.child});

  final Widget child;

  @override
  State<DitheredBackground> createState() => _DitheredBackgroundState();
}

class _DitheredBackgroundState extends State<DitheredBackground> {
  ui.Image? _img; // own handle (clone) of the shared image
  int _w = 0;
  int _h = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mq = MediaQuery.of(context);
    final w = (mq.size.width * mq.devicePixelRatio).round();
    final h = (mq.size.height * mq.devicePixelRatio).round();
    if (w <= 0 || h <= 0 || (w == _w && h == _h)) return;
    _w = w;
    _h = h;
    // Usually ready instantly (built at startup), so no flash of a plain gradient.
    final ready = DitheredGradientCache.takeReady(w, h);
    if (ready != null) {
      _swap(ready);
      return;
    }
    DitheredGradientCache.ensure(w, h).then((_) {
      if (!mounted || w != _w || h != _h) return;
      final img = DitheredGradientCache.takeReady(w, h);
      if (img != null) setState(() => _swap(img));
    }, onError: (_) {});
  }

  void _swap(ui.Image next) {
    _img?.dispose();
    _img = next;
  }

  @override
  void dispose() {
    _img?.dispose();
    _img = null;
    super.dispose();
  }

  // Same curve as the pixels, as many stops, for the brief moment before the
  // dithered image exists (first launch on a very slow phone only).
  static final LinearGradient _fallback = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      for (var k = 0; k <= 32; k++)
        Color.fromARGB(255, backgroundGreyAt(k / 32).round(),
            backgroundGreyAt(k / 32).round(),
            (backgroundGreyAt(k / 32) + _blueBoostAt(k / 32)).round()),
    ],
    stops: [for (var k = 0; k <= 32; k++) k / 32],
  );

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: _img == null
              ? DecoratedBox(decoration: BoxDecoration(gradient: _fallback))
              : RawImage(
                  image: _img,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.none,
                ),
        ),
        widget.child,
      ],
    );
  }
}
