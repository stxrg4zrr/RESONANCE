import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../player_controller.dart';
import '../screens/now_playing_screen.dart';
import '../theme.dart';
import 'cover_image.dart';
import 'expandable_fab_menu.dart'
    show kFabSpinDuration, kFabSpinCurve, kFabSpinTurns, kFabHaptic, FabHaptic, fabHaptic;
import 'fade_route.dart';
import 'pc_controls.dart';

Future<void> shuffleWholeLibrary(BuildContext context) async {
  final store = context.read<LibraryStore>();
  final pl = context.read<PlayerController>();
  final all = store.allAudio;
  if (all.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Eat a tape first')));
    return;
  }
  await pl.shuffleAllFast(all);
}

/// Bottom bar: "Swipe to Shuffle" when idle, the mini-player when something is
/// playing (swipe left = next, right = previous, tap = Now Playing), plus a
/// square button on the right:
///  - [onPlus]: the "+" button. It spins into an "X" diamond while [fabOpen].
///  - [onDots]: a "..." button (used on playlist pages).
// Tape Eater look: dark GREY, slightly see-through (the list shows faintly
// behind it) for the pill and the square button next to it.
const Color _kDeckPill = Color(0xD9262626);

class BottomDeck extends StatefulWidget {
  const BottomDeck({
    super.key,
    this.fabOpen = false,
    this.onPlus,
    this.haptic = kFabHaptic,
    this.onDots,
    this.showProgress = false,
  });

  final bool fabOpen;
  final VoidCallback? onPlus;

  /// Tiny vibration the moment the "+" is pressed (FabHaptic.none = off).
  final FabHaptic haptic;
  final VoidCallback? onDots;
  final bool showProgress;

  @override
  State<BottomDeck> createState() => _BottomDeckState();
}

class _BottomDeckState extends State<BottomDeck> {
  double _dx = 0;

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    final r = pl.current;

    final body = Container(
      height: 60,
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: _kDeckPill,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Transform.translate(
        offset: Offset(_dx.clamp(-120.0, 120.0).toDouble(), 0),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 44,
                height: 44,
                child: CoverImage(path: r?.album.coverPath, cacheWidth: 140),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: r == null
                  ? const Text(
                      'Swipe to Shuffle',
                      style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w300),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14.8,
                              fontWeight: FontWeight.w400,
                              color: Colors.white),
                        ),
                        Text(
                          r.album.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: kRowMuted, fontSize: 12.5),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );

    final pillBox = (r != null)
        ? ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              children: [
                body,
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: _DeckProgress(pl),
                ),
              ],
            ),
          )
        : body;

    final pill = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (r == null) {
          shuffleWholeLibrary(context);
        } else {
          openNowPlaying(context);
        }
      },
      onHorizontalDragUpdate: (d) => setState(() => _dx += d.delta.dx),
      onHorizontalDragEnd: (d) {
        final moved = _dx;
        final v = d.primaryVelocity ?? 0;
        setState(() => _dx = 0);
        final swiped = moved.abs() > 60 || v.abs() > 700;
        if (!swiped) return;
        if (r == null) {
          shuffleWholeLibrary(context);
        } else if (moved < 0 || v < 0) {
          pl.next();
        } else {
          pl.previous();
        }
      },
      child: widget.onDots != null
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: kBlack,
                borderRadius: BorderRadius.circular(20),
              ),
              child: pillBox,
            )
          : pillBox,
    );

    Widget? trailing;
    if (widget.onPlus != null) {
      // Tape Eater spin, measured frame by frame from the reference video:
      // the whole square (with its "+") turns 135 degrees (kFabSpinTurns =
      // 0.375) clockwise in ~250 ms with a hard ease-out (easeOutQuint): fast
      // at the start, braking at the end. "+" becomes an "X" and the square a
      // diamond. Closing turns the same 135 degrees back. No overshoot.
      // Tune kFabSpinDuration / kFabSpinCurve in expandable_fab_menu.dart.
      // A tiny tick is felt the moment the button is touched. No tint/splash.
      trailing = GestureDetector(
        onTapDown: (_) => fabHaptic(widget.haptic),
        onTap: widget.onPlus,
        child: AnimatedRotation(
          turns: widget.fabOpen ? kFabSpinTurns : 0.0,
          duration: kFabSpinDuration,
          curve: kFabSpinCurve,
          child: Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: _kDeckPill,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Icon(Icons.add, size: 28),
          ),
        ),
      );
    } else if (widget.onDots != null) {
      // On tape / playlist pages the "+" of the home screen turns into "..."
      // while the page fades in, and turns back into "+" while it fades out.
      final progress = routeProgress(context);
      trailing = GestureDetector(
        onTap: widget.onDots,
        child: Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: kBlack,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Container(
            decoration: BoxDecoration(
              color: _kDeckPill,
              borderRadius: BorderRadius.circular(20),
            ),
            child: AnimatedBuilder(
              animation: progress,
              builder: (context, _) {
                final t = Curves.easeInOut.transform(progress.value.clamp(0.0, 1.0).toDouble());
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: 1 - t,
                      child: Transform.rotate(
                        angle: t * pi / 2,
                        child: const Icon(Icons.add, size: 28),
                      ),
                    ),
                    Opacity(
                      opacity: t,
                      child: Transform.rotate(
                        angle: (t - 1) * pi / 2,
                        child: const Icon(Icons.more_horiz, size: 28),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: Row(
          children: [
            if (PcBarScope.of(context)) const Spacer() else Expanded(child: pill),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing,
            ],
          ],
        ),
      ),
    );
  }
}

class _DeckProgress extends StatelessWidget {
  const _DeckProgress(this.pl);

  final PlayerController pl;

  @override
  Widget build(BuildContext context) {
    // Tape Eater: the bar sits inset from the rounded corners (so the corners
    // never cut it), has round ends and a small gap between the played part
    // and the rest.
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
      child: StreamBuilder<Duration>(
        stream: pl.positionStream,
        builder: (context, snap) {
          final total = pl.duration?.inMilliseconds ?? 0;
          final pos = snap.data?.inMilliseconds ?? 0;
          final f = total > 0 ? (pos / total).clamp(0.0, 1.0).toDouble() : 0.0;
          return SizedBox(
            height: 2,
            child: LayoutBuilder(
              builder: (context, c) {
                const gap = 4.0;
                final w = c.maxWidth;
                var played = w * f;
                if (f > 0 && f < 1) played = played.clamp(3.0, w - gap - 3.0).toDouble();
                final rest = f >= 1 ? 0.0 : (f <= 0 ? w : w - played - gap);
                final r = BorderRadius.circular(1);
                return Row(
                  children: [
                    if (played > 0)
                      Container(
                        width: played,
                        decoration: BoxDecoration(color: kChipOrange, borderRadius: r),
                      ),
                    if (played > 0 && rest > 0) const SizedBox(width: gap),
                    if (rest > 0)
                      Container(
                        width: rest,
                        decoration: BoxDecoration(
                            color: const Color(0xFF3A3A3C), borderRadius: r),
                      ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}
