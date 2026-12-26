import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'theme.dart';

/// The main color of a tape's cover (used for the glow behind a tape and for
/// the lyrics screen / lyrics bubble). Cached per file path.
class ArtColor {
  static final Map<String, Color> _cache = {};

  static final Map<String, List<Color>> _themes = {};

  static final Map<String, Color> _spines = {};

  /// The color of a sleeve's spine: the most common color along the cover's
  /// edge, so a white cover gets a white spine. Filled by [of].
  static Color? spine(String? path) => path == null ? null : _spines[path];

  static Color? cached(String? path) => path == null ? null : _cache[path];

  /// Player background colors of a cover, top to bottom. Filled by [of].
  static List<Color>? cachedTheme(String? path) => path == null ? null : _themes[path];

  static final Map<String, Future<Color?>> _pending = {};

  static Future<Color?> of(String? path) {
    if (path == null) return Future.value();
    final hit = _cache[path];
    if (hit != null) return Future.value(hit);
    // Lists ask again on every frame of a scroll: decode each cover only once.
    return _pending[path] ??= _read(path).whenComplete(() {
      _pending.remove(path);
    });
  }

  static Future<Color?> _read(String path) async {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final codec = await ui.instantiateImageCodec(await f.readAsBytes(), targetWidth: 48);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final height = frame.image.height;
      frame.image.dispose();
      if (data == null) return null;
      final n = data.lengthInBytes ~/ 4;
      final out = _dominant(data, 0, n) ?? _average(data, 0, n);
      // The screen takes its top color from the cover's top third, the color
      // behind the record from the whole cover, and its bottom color from the
      // cover's edge (black edge = black bottom, blue edge = blue bottom).
      final third = height ~/ 3 * 48;
      _themes[path] = themeFrom([
        _dominant(data, 0, third) ?? out,
        out,
        _commonEdge(data, height),
      ]);
      _spines[path] = _commonEdge(data, height);
      _cache[path] = out;
      return out;
    } catch (_) {
      return null;
    }
  }

  /// Shapes the top, main and edge colors of a cover into a background:
  /// a deep shade of the cover's color that runs down into its edge color.
  /// Lightness is capped, so the screen never washes out to a pale fade.
  static List<Color> themeFrom(List<Color> c) {
    Color tone(Color from, double min, double max) {
      final h = HSLColor.fromColor(from);
      return h
          .withSaturation(h.saturation.clamp(0.0, 0.80).toDouble())
          .withLightness(h.lightness.clamp(min, max).toDouble())
          .toColor();
    }

    final top = tone(c[0], .06, .17);
    final main = tone(c[1], .10, .23);
    final edge = tone(c[2], .0, .30);
    return [top, main, Color.lerp(main, edge, .6)!, edge];
  }

  /// Groups similar pixels of the 3 px border and averages the biggest group,
  /// so lettering or a detail touching the edge does not tint the result.
  static Color _commonEdge(ByteData data, int height) {
    final groups = <int, List<int>>{}; // key -> [count, r, g, b]
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < 48; x++) {
        if (x >= 3 && x < 45 && y >= 3 && y < height - 3) continue;
        final i = (y * 48 + x) * 4;
        final r = data.getUint8(i), g = data.getUint8(i + 1), b = data.getUint8(i + 2);
        final v = groups.putIfAbsent((r >> 5) << 6 | (g >> 5) << 3 | (b >> 5), () => [0, 0, 0, 0]);
        v[0]++;
        v[1] += r;
        v[2] += g;
        v[3] += b;
      }
    }
    if (groups.isEmpty) return const Color(0xFF333333);
    final top = groups.values.reduce((a, b) => a[0] >= b[0] ? a : b);
    return Color.fromARGB(255, top[1] ~/ top[0], top[2] ~/ top[0], top[3] ~/ top[0]);
  }

  static Color _average(ByteData data, int from, int to) {
    if (to <= from) return const Color(0xFF5A5A5A);
    var r = 0, g = 0, b = 0;
    for (var i = from; i < to; i++) {
      r += data.getUint8(i * 4);
      g += data.getUint8(i * 4 + 1);
      b += data.getUint8(i * 4 + 2);
    }
    final n = to - from;
    return Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n);
  }

  /// Dominant color of the pixels [from, to), or null if they are grey.
  /// Every colorful pixel votes for its hue (24 bins of 15 deg) with weight
  /// saturation x brightness. Greys, blacks and whites do not vote, so a black
  /// cover with a rainbow is judged by the rainbow, and a busy cover by the
  /// color that covers the most area - not by an average of everything (an
  /// average turns blue + orange into muddy yellow).
  static Color? _dominant(ByteData data, int from, int to) {
    const bins = 24;
    final votes = List<double>.filled(bins, 0);
    final hues = <double>[];
    final ws = <double>[];
    final rs = <int>[], gs = <int>[], bs = <int>[];
    var total = 0.0;
    for (var i = from; i < to; i++) {
      final pr = data.getUint8(i * 4), pg = data.getUint8(i * 4 + 1), pb = data.getUint8(i * 4 + 2);
      final hsv = HSVColor.fromColor(Color.fromARGB(255, pr, pg, pb));
      if (hsv.value < 0.15 || hsv.saturation < 0.22) continue;
      final w = hsv.saturation * hsv.value;
      votes[(hsv.hue / 15).floor() % bins] += w;
      total += w;
      hues.add(hsv.hue);
      ws.add(w);
      rs.add(pr);
      gs.add(pg);
      bs.add(pb);
    }
    if (to <= from || total < (to - from) * 0.02) return null;
    // strongest hue, counting its two neighbours so one color is not split
    var best = 0;
    var bestV = -1.0;
    for (var k = 0; k < bins; k++) {
      final v = votes[k] + 0.5 * (votes[(k + 1) % bins] + votes[(k + bins - 1) % bins]);
      if (v > bestV) {
        bestV = v;
        best = k;
      }
    }
    final center = best * 15 + 7.5;
    double r = 0, g = 0, b = 0, wt = 0;
    for (var i = 0; i < hues.length; i++) {
      var d = (hues[i] - center).abs();
      if (d > 180) d = 360 - d;
      if (d > 25) continue;
      r += rs[i] * ws[i];
      g += gs[i] * ws[i];
      b += bs[i] * ws[i];
      wt += ws[i];
    }
    if (wt <= 0) return null;
    return Color.fromARGB(255, (r / wt).round(), (g / wt).round(), (b / wt).round());
  }

  /// Dark, rich version for backgrounds.
  static Color deep(Color c, {double l = 0.24}) {
    final h = HSLColor.fromColor(c);
    final s = h.saturation < 0.08 ? h.saturation : h.saturation.clamp(0.35, 0.85).toDouble();
    return h.withLightness(l).withSaturation(s).toColor();
  }

  /// Light, soft version for text on those backgrounds.
  static Color light(Color c) {
    final h = HSLColor.fromColor(c);
    final s = h.saturation < 0.08 ? h.saturation : h.saturation.clamp(0.3, 0.7).toDouble();
    return h.withLightness(0.82).withSaturation(s).toColor();
  }
}

/// Gives its builder the color of a cover (app color until it is known).
class TapeColorBuilder extends StatefulWidget {
  const TapeColorBuilder({super.key, required this.path, required this.builder});

  final String? path;
  final Widget Function(BuildContext context, Color color) builder;

  @override
  State<TapeColorBuilder> createState() => _TapeColorBuilderState();
}

class _TapeColorBuilderState extends State<TapeColorBuilder> {
  Color? _c;

  @override
  void initState() {
    super.initState();
    _c = ArtColor.cached(widget.path);
    _load();
  }

  @override
  void didUpdateWidget(covariant TapeColorBuilder old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      _c = ArtColor.cached(widget.path) ?? _c;
      _load();
    }
  }

  Future<void> _load() async {
    final p = widget.path;
    final c = await ArtColor.of(p);
    if (!mounted || p != widget.path) return;
    if (c != null && c != _c) setState(() => _c = c);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _c ?? kChipOrange);
}

/// Spotify-style glow at the top of a tape page: the cover's color fading
/// down into the background. Put it in a Stack behind the content.
class TapeGlow extends StatelessWidget {
  const TapeGlow({super.key, required this.path, this.height = 560});

  final String? path;
  final double height;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: TapeColorBuilder(
        path: path,
        builder: (context, c) {
          final deep = ArtColor.deep(c, l: 0.30);
          return AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            height: height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [deep, deep.withAlpha(0x66), deep.withAlpha(0)],
                stops: const [0, 0.55, 1],
              ),
            ),
          );
        },
      ),
    );
  }
}
