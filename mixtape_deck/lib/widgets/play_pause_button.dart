import 'package:flutter/material.dart';

/// Play / pause button with a tiny animation instead of the grey splash circle:
/// the icon morphs between play and pause, and the button gives a soft
/// "press in, spring back" pop. No ink, no highlight.
class PlayPauseButton extends StatefulWidget {
  const PlayPauseButton({
    super.key,
    required this.playing,
    required this.onTap,
    this.size = 40,
    this.color = Colors.white,
    this.background,
    this.diameter,
  });

  final bool playing;
  final VoidCallback onTap;

  /// Icon size.
  final double size;
  final Color color;

  /// Optional filled circle behind the icon (e.g. the white Lyrics button).
  final Color? background;

  /// Tap area / circle size. Defaults to a bit bigger than the icon.
  final double? diameter;

  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton>
    with TickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: widget.playing ? 1 : 0,
  );
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 1,
  );

  @override
  void didUpdateWidget(PlayPauseButton old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) {
      // Also follows changes that did not come from this button
      // (lock screen, Bluetooth, sleep timer).
      widget.playing ? _morph.forward() : _morph.reverse();
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    _pop.dispose();
    super.dispose();
  }

  void _down() => _pop.animateTo(0, duration: const Duration(milliseconds: 90), curve: Curves.easeOut);

  void _up() => _pop.animateTo(1, duration: const Duration(milliseconds: 420), curve: Curves.elasticOut);

  @override
  Widget build(BuildContext context) {
    final d = widget.diameter ?? widget.size * 1.5;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _down(),
      onTapCancel: _up,
      onTapUp: (_) => _up(),
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: Listenable.merge([_morph, _pop]),
        builder: (context, _) {
          // 0.86 pressed -> 1.0 rest (springs slightly past 1 on release).
          final scale = 0.86 + 0.14 * _pop.value;
          final curved = Curves.easeInOutCubic.transform(_morph.value);
          return SizedBox(
            width: d,
            height: d,
            child: Transform.scale(
              scale: scale,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.background,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Transform.scale(
                    // The icon breathes a little while it morphs.
                    scale: 1 + 0.08 * (1 - (2 * curved - 1).abs()),
                    child: AnimatedIcon(
                      icon: AnimatedIcons.play_pause,
                      progress: AlwaysStoppedAnimation<double>(curved),
                      size: widget.size,
                      color: widget.color,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
