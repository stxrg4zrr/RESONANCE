import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Vertical gradient with fine grain, so dark colors don't show as stripes.
class DitheredGradient extends StatefulWidget {
  const DitheredGradient(
      {super.key, required this.colors, required this.stops});

  final List<Color> colors;
  final List<double> stops;

  @override
  State<DitheredGradient> createState() => _DitheredGradientState();
}

class _DitheredGradientState extends State<DitheredGradient> {
  ui.Image? _image;
  String? _key;

  void _make(int h) {
    final colors = widget.colors, stops = widget.stops;
    final key = '$h ${colors.map((c) => c.value).join(',')}';
    if (key == _key) return;
    _key = key;
    const w = 128;
    final rnd = math.Random(7);
    final out = Uint8List(w * h * 4);
    var i = 0, s = 0;
    for (var y = 0; y < h; y++) {
      final t = y / math.max(1, h - 1);
      while (s < stops.length - 2 && t > stops[s + 1]) {
        s++;
      }
      final f = ((t - stops[s]) / (stops[s + 1] - stops[s])).clamp(0.0, 1.0);
      final a = colors[s].value, b = colors[s + 1].value;
      for (var x = 0; x < w; x++) {
        final noise = rnd.nextDouble() + rnd.nextDouble() - .5;
        for (final shift in const [16, 8, 0]) {
          final from = (a >> shift) & 0xFF, to = (b >> shift) & 0xFF;
          out[i++] = (from + (to - from) * f + noise).floor().clamp(0, 255);
        }
        out[i++] = 255;
      }
    }
    ui.decodeImageFromPixels(out, w, h, ui.PixelFormat.rgba8888, (img) {
      if (!mounted || key != _key) return img.dispose();
      setState(() => _image = img); // RawImage keeps its own handle
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final dpr = MediaQuery.of(context).devicePixelRatio;
        _make(math.max(2, (box.maxHeight * dpr).round()));
        final img = _image;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 600),
          child: img == null
              ? ColoredBox(color: widget.colors.last)
              : RawImage(
                  key: ObjectKey(img),
                  image: img,
                  width: box.maxWidth,
                  height: box.maxHeight,
                  fit: BoxFit.none,
                  repeat: ImageRepeat.repeat,
                  scale: dpr,
                  filterQuality: FilterQuality.none,
                ),
        );
      });
}
