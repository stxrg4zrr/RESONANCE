import 'dart:io';
import 'dart:math';
import 'dart:ui' show FontVariation, ImageFilter, lerpDouble;

import 'package:flutter/material.dart';

import '../art_color.dart';
import '../models.dart';
import '../widgets/cover_image.dart';

/// Decodes an album's cover and label color before it has to be shown.
Future<void> warmSleeve(BuildContext context, Album a) async {
  final path = a.coverPath;
  if (path == null || !context.mounted || !File(path).existsSync()) return;
  // Same size as the stack asks for, so it finds this copy in the image cache.
  await precacheImage(ResizeImage(FileImage(File(path)), width: 800), context, onError: (_, __) {});
  await ArtColor.of(path);
}

/// Endless 3D stack of record sleeves: one item per ALBUM.
class VinylStack extends StatefulWidget {
  const VinylStack({super.key, required this.albums, required this.headline, required this.onPick});
  final List<Album> albums;
  final bool headline;
  final ValueChanged<Album> onPick;
  @override
  State<VinylStack> createState() => _VinylStackState();
}

class _VinylStackState extends State<VinylStack> {
  ScrollController? _scroll;
  int? _warmedAt; // first visible item when the sleeves around it were loaded

  /// Loads the sleeves just outside the screen, in both directions.
  void _warmAround(int first, int last) {
    if (first == _warmedAt || widget.albums.isEmpty) return;
    _warmedAt = first;
    final n = widget.albums.length;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (var k = 1; k <= 8; k++) {
        warmSleeve(context, widget.albums[(last + k) % n]);
        warmSleeve(context, widget.albums[(first - k) % n]);
      }
    });
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF0D0D0D),
      child: LayoutBuilder(builder: (context, box) {
        // An upright screen gets this same stack turned a quarter turn, so the
        // sleeves run top to bottom. A sideways screen keeps them left to right.
        final upright = box.maxHeight > box.maxWidth;
        final s = min(box.maxWidth / 360, box.maxHeight / 480);
        // The stack's own box, with the sides swapped when it is turned.
        final area = upright ? box.flipped : box;
        final g = min(area.maxWidth / 360, area.maxHeight / 480);
        final ext = 92 * g, w = 280 * g;
        final n = widget.albums.length;
        final loop = n >= 5; // with only a few albums, show each one once
        final scroll = _scroll ??= ScrollController(initialScrollOffset: loop ? n * 1000 * ext : 0);
        final stack = Stack(children: [
          AnimatedBuilder(
            animation: scroll,
            builder: (_, __) {
              final off = scroll.hasClients ? scroll.offset : scroll.initialScrollOffset;
              final pad = loop ? 0.0 : (area.maxWidth - ext) / 2;
              double x(int i) => pad + i * ext - off + ext / 2;
              var first = ((off - pad) / ext).floor() - 4;
              var last = ((off - pad + area.maxWidth) / ext).ceil() + 4;
              if (!loop) {
                first = max(first, 0);
                last = min(last, n - 1);
              }
              _warmAround(first, last);
              final order = [for (var i = first; i <= last; i++) i]
                ..sort((p, q) => (x(q) - area.maxWidth / 2).abs().compareTo((x(p) - area.maxWidth / 2).abs()));
              return Stack(children: [
                for (final i in order)
                  Positioned(
                    key: ValueKey(i),
                    left: x(i) - ext / 2,
                    width: ext,
                    top: 0,
                    bottom: 0,
                    child: _item(widget.albums[i % n], x(i), area, g, ext, w),
                  ),
              ]);
            },
          ),
          // Invisible list on top: it does the momentum scrolling and the taps.
          ListView.builder(
            controller: scroll,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: loop ? 0 : (area.maxWidth - ext) / 2),
            itemExtent: ext,
            itemCount: loop ? null : n,
            itemBuilder: (_, i) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onPick(widget.albums[i % n]),
            ),
          ),
        ]);
        return Stack(children: [
          Positioned.fill(child: upright ? RotatedBox(quarterTurns: 1, child: stack) : stack),
          if (widget.headline)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Container(
                  padding: EdgeInsets.fromLTRB(20 * s, 90 * s, 20 * s, 48 * s),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x000D0D0D), Color(0xEE0D0D0D)],
                    ),
                  ),
                  child: Text('Your music, reimagined as records. Pick an album to start.',
                      style: TextStyle(color: Colors.white, fontSize: 28 * s, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
        ]);
      }),
    );
  }

  Widget _item(Album a, double x, BoxConstraints box, double s, double ext, double w) {
    final d = ((x - box.maxWidth / 2) / (box.maxWidth / 2)).clamp(-1.0, 1.0);
    final left = d < 0;
    final tilt = pi / 2 - d.abs() * .8;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        top: (box.maxHeight - w) / 2,
        height: w,
        width: w,
        left: left ? ext / 2 + 6.5 * s : ext / 2 - 6.5 * s - w,
        child: Transform(
          alignment: left ? Alignment.centerLeft : Alignment.centerRight,
          transform: Matrix4.identity()
            ..setEntry(3, 2, .0015)
            ..rotateY(left ? -tilt : tilt),
          // Not "medium": its mipmaps smear a sleeve that is seen at an angle.
          child: CoverImage(path: a.coverPath, cacheWidth: 800, filterQuality: FilterQuality.high),
        ),
      ),
      Positioned(
        top: (box.maxHeight - w) / 2,
        height: w,
        left: ext / 2 - 7 * s,
        width: 14 * s,
        // The spine stands upright, its title read from bottom to top.
        child: RotatedBox(quarterTurns: 3, child: _spine(a, s)),
      ),
    ]);
  }

  Widget _spine(Album a, double s) => FutureBuilder<Color?>(
        key: ValueKey(a.coverPath),
        future: ArtColor.of(a.coverPath),
        initialData: ArtColor.cached(a.coverPath),
        builder: (_, snap) {
          final c = ArtColor.cached(a.coverPath) ?? const Color(0xFF333333);
          final ink = c.computeLuminance() > .4 ? Colors.black : Colors.white;
          return Container(
            // Light falls from the top of the sleeve (right side here, turned).
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [Color.lerp(c, Colors.black, .05)!, c]),
            ),
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: 6 * s),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: a.title, style: const TextStyle(fontWeight: FontWeight.w700, fontVariations: [FontVariation('wght', 700)])),
                TextSpan(text: ' ${a.artist}'),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontVariations: const [FontVariation('wght', 400)],
                  color: ink,
                  fontSize: 9.5 * s,
                  height: 1.2),
            ),
          );
        },
      );
}

/// ~2 s: cover flies to the middle, sleeve slides left, record grows into place.
class VinylReveal extends StatelessWidget {
  const VinylReveal({super.key, required this.album, required this.record, required this.onDone});
  final Album album;
  final Widget record; // the player's own 428 dp record
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 2),
      duration: const Duration(seconds: 2),
      onEnd: onDone,
      builder: (context, t, _) => LayoutBuilder(builder: (context, box) {
        final s = min(box.maxWidth / 360, box.maxHeight / 780);
        double part(double a, double b) => Curves.easeInOut.transform(((t - a) / (b - a)).clamp(0.0, 1.0));
        final fly = part(0, .5), slide = part(1.1, 1.4), move = part(1.6, 2);
        final center = Offset(box.maxWidth / 2, 300 * s);
        final rc = Offset.lerp(center, Offset(97 * s, 278 * s), move)!;
        final side = lerpDouble(120, 280, fly)! * s;
        return Opacity(
          opacity: 1 - part(1.85, 2),
          child: Stack(children: [
            Positioned.fill(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60, tileMode: TileMode.clamp),
                child: CoverImage(path: album.coverPath, cacheWidth: 60),
              ),
            ),
            const Positioned.fill(child: ColoredBox(color: Colors.black38)),
            if (t > 1.1)
              Positioned(
                left: rc.dx - 214 * s,
                top: rc.dy - 214 * s,
                width: 428 * s,
                height: 428 * s,
                child: Transform.scale(scale: lerpDouble(270 / 428, 1, move), child: record),
              ),
            Positioned(
              left: center.dx - side / 2 - slide * box.maxWidth,
              top: center.dy - side / 2 + (1 - fly) * 200 * s,
              width: side,
              height: side,
              child: Transform.rotate(angle: (1 - fly) * .26, child: CoverImage(path: album.coverPath, cacheWidth: 1000)),
            ),
          ]),
        );
      }),
    );
  }
}

/// Three coach marks over a blue gradient with the dock.
class VinylCoach extends StatefulWidget {
  const VinylCoach({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<VinylCoach> createState() => _VinylCoachState();
}

class _VinylCoachState extends State<VinylCoach> with SingleTickerProviderStateMixin {
  int _i = 0;
  late final AnimationController _drift =
      AnimationController(vsync: this, duration: const Duration(seconds: 7))..repeat(reverse: true);

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  static const _cards = [
    ('Now Playing', "See what's playing now and enjoy a record-inspired experience.", Icons.play_circle),
    ('Library', 'Find your saved albums and playlists, and flip through them like records.', Icons.album),
    ('Queue', "Check what's up next and take control of your playback queue.", Icons.queue_music),
  ];
  static const _order = [1, 0, 2]; // dock: Library, Now Playing, Queue

  @override
  Widget build(BuildContext context) {
    final c = _cards[_i];
    final last = _i == 2;
    return AnimatedBuilder(
      animation: _drift,
      builder: (_, child) {
        final t = Curves.easeInOut.transform(_drift.value);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(-1 + 2 * t, -1),
              end: Alignment(1 - 2 * t, 1),
              colors: const [Color(0xFF0B1630), Color(0xFF4B55B8), Color(0xFF5C9AD6), Color(0xFF12224A)],
              stops: [0, .25 + .2 * t, .65 + .15 * t, 1],
            ),
          ),
          child: child,
        );
      },
      child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: const Color(0xF21C1C1E), borderRadius: BorderRadius.circular(24)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(c.$1, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(c.$2, style: const TextStyle(color: Colors.white70, fontSize: 14)),
            const SizedBox(height: 14),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('${_i + 1}/3', style: const TextStyle(color: Colors.white54)),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: last ? Colors.white : null,
                  foregroundColor: last ? Colors.black : Colors.white,
                ),
                onPressed: last ? widget.onDone : () => setState(() => _i++),
                child: Text(last ? 'Start to Explore' : 'Next'),
              ),
            ]),
          ]),
        ),
        SizedBox(
          width: 180,
          child: Column(children: [
            Align(alignment: Alignment((_order[_i] - 1).toDouble(), 0), child: const Icon(Icons.arrow_drop_down, color: Color(0xF21C1C1E), size: 32)),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              for (final k in [1, 0, 2])
                Icon(_cards[k].$3, size: 30, color: k == _i ? Colors.white : Colors.white30),
            ]),
          ]),
        ),
      ]),
      ),
    );
  }
}
