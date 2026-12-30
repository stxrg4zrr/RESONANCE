import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'cover_image.dart';
import 'import_ring.dart';

/// How long the "swallow" lasts. Saving never starts before it ends.
const kSwallowTime = Duration(milliseconds: 2600);

/// The song covers spiral into a black hole, the big cover gets sucked in
/// last, the hole pops and turns into the progress ring.
class ExportOverlay extends StatefulWidget {
  const ExportOverlay(
      {super.key,
      required this.progress,
      required this.name,
      required this.cover,
      required this.songCovers,
      required this.count});

  final ValueNotifier<double> progress;
  final String name;
  final String? cover;
  final List<String?> songCovers;
  final int count;

  @override
  State<ExportOverlay> createState() => _ExportOverlayState();
}

class _ExportOverlayState extends State<ExportOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: kSwallowTime)..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// A cover at [from] (offset from the center) spiralling in as t goes 0..1.
  Widget _item(String? path, double size, Offset from, double t) {
    final e = Curves.easeInCubic.transform(t.clamp(0.0, 1.0).toDouble());
    final a = e * math.pi * 1.6;
    final left = from * (1 - e);
    final pos = Offset(left.dx * math.cos(a) - left.dy * math.sin(a),
        left.dx * math.sin(a) + left.dy * math.cos(a));
    return Transform.translate(
      offset: pos,
      child: Transform.rotate(
        angle: a * 2,
        child: Transform.scale(
          scale: 1 - e,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(size * .12 + e * size * .4),
            child: SizedBox(
                width: size,
                height: size,
                child: CoverImage(path: path, cacheWidth: size.round() * 3)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.of(context).size.shortestSide;
    final n = widget.songCovers.length;
    return PopScope(
      canPop: false,
      child: Material(
        color: kBlack,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final v = _c.value;
            if (v >= 1) {
              return Center(
                child: ValueListenableBuilder<double>(
                  valueListenable: widget.progress,
                  builder: (context, p, _) => ImportRing(
                    progress: p,
                    done: 0,
                    total: 0,
                    title: 'Exporting ${widget.name}',
                    subtitle:
                        '${widget.count} ${widget.count == 1 ? 'song' : 'songs'}',
                  ),
                ),
              );
            }
            // The hole opens, stays hungry, then closes with a pop.
            final open = Curves.easeOutBack
                .transform((v / .25).clamp(0.0, 1.0).toDouble());
            final close = ((v - .86) / .14).clamp(0.0, 1.0).toDouble();
            final hole = 190 *
                open *
                (1 + .06 * math.sin(v * 40)) *
                (1 - Curves.easeInBack.transform(close));
            return Stack(alignment: Alignment.center, children: [
              Container(
                width: math.max(0.0, hole),
                height: math.max(0.0, hole),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: kBlack,
                  boxShadow: [
                    BoxShadow(
                        color: kOrange.withAlpha(0xB0),
                        blurRadius: 50,
                        spreadRadius: 6)
                  ],
                ),
              ),
              for (var i = 0; i < n; i++)
                _item(
                    widget.songCovers[i],
                    54,
                    Offset.fromDirection(
                        i * 2 * math.pi / n, short * .42 * open),
                    (v - .2 - i * .04) / .4),
              _item(widget.cover, short * .5, Offset.zero, (v - .5) / .38),
            ]);
          },
        ),
      ),
    );
  }
}
