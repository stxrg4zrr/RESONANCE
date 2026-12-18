import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'theme.dart';

/// The main color of a tape's cover (used for the glow behind a tape and for
/// the lyrics screen / lyrics bubble). Cached per file path.
class ArtColor {
  static final Map<String, Color> _cache = {};

  static Color? cached(String? path) => path == null ? null : _cache[path];

  static Future<Color?> of(String? path) async {
    if (path == null) return null;
    final hit = _cache[path];
    if (hit != null) return hit;
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final codec = await ui.instantiateImageCodec(await f.readAsBytes(), targetWidth: 48);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      if (data == null) return null;
      // Dominant hue: every colorful pixel votes for its hue (24 bins of 15 deg)
      // with weight saturation x brightness. Greys, blacks and whites do not
      // vote, so a black cover with a rainbow is judged by the rainbow, and a
      // busy cover by the color that covers the most area - not by an average
      // of everything (an average turns blue + orange into muddy yellow).
      const bins = 24;
      final votes = List<double>.filled(bins, 0);
      final hues = <double>[];
      final ws = <double>[];
      final rs = <int>[], gs = <int>[], bs = <int>[];
      double ar = 0, ag = 0, ab = 0;
      final n = data.lengthInBytes ~/ 4;
      for (var i = 0; i < n; i++) {
        final pr = data.getUint8(i * 4), pg = data.getUint8(i * 4 + 1), pb = data.getUint8(i * 4 + 2);
        ar += pr;
        ag += pg;
        ab += pb;
        final hsv = HSVColor.fromColor(Color.fromARGB(255, pr, pg, pb));
        if (hsv.value < 0.15 || hsv.saturation < 0.22) continue;
        final w = hsv.saturation * hsv.value;
        votes[(hsv.hue / 15).floor() % bins] += w;
        hues.add(hsv.hue);
        ws.add(w);
        rs.add(pr);
        gs.add(pg);
        bs.add(pb);
      }
      Color out;
      var total = 0.0;
      for (final v in votes) {
        total += v;
      }
      if (n == 0 || total < n * 0.02) {
        // grey / black & white cover: use the plain average
        out = Color.fromARGB(255, n == 0 ? 90 : (ar / n).round(), n == 0 ? 90 : (ag / n).round(),
            n == 0 ? 90 : (ab / n).round());
      } else {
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
        out = wt <= 0
            ? Color.fromARGB(255, (ar / n).round(), (ag / n).round(), (ab / n).round())
            : Color.fromARGB(255, (r / wt).round(), (g / wt).round(), (b / wt).round());
      }
      _cache[path] = out;
      return out;
    } catch (_) {
      return null;
    }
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
