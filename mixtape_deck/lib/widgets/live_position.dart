import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../lyrics.dart';
import '../player_controller.dart';

/// Runs a frame callback (60 fps) while the song is playing and stops it
/// while paused, so nothing is scheduled when nothing moves.
class LiveClock {
  LiveClock({
    required this.vsync,
    required this.pl,
    required this.onTick,
    this.onReport,
  }) {
    _ticker = vsync.createTicker((_) => onTick());
    pl.addListener(_sync);
    _sub = pl.reportedPosition.listen((_) => onReport?.call());
    _sync();
  }

  final TickerProvider vsync;
  final PlayerController pl;
  final VoidCallback onTick;

  /// Called for every (slow) position report: also fires while paused, so a
  /// seek on a paused song is still followed.
  final VoidCallback? onReport;

  late final Ticker _ticker;
  StreamSubscription<Duration>? _sub;

  void _sync() {
    if (pl.playing && !_ticker.isActive) {
      _ticker.start();
    } else if (!pl.playing && _ticker.isActive) {
      _ticker.stop();
      onTick(); // show the final resting position
    }
  }

  void dispose() {
    pl.removeListener(_sync);
    _sub?.cancel();
    _ticker.dispose();
  }
}

/// Gives the builder the exact position of the song on every frame.
class LivePosition extends StatefulWidget {
  const LivePosition({super.key, required this.builder});

  final Widget Function(BuildContext context, Duration position) builder;

  @override
  State<LivePosition> createState() => _LivePositionState();
}

class _LivePositionState extends State<LivePosition>
    with SingleTickerProviderStateMixin {
  late final PlayerController _pl;
  late final ValueNotifier<Duration> _pos;
  late final LiveClock _clock;

  @override
  void initState() {
    super.initState();
    _pl = context.read<PlayerController>();
    _pos = ValueNotifier(_pl.livePosition);
    _clock = LiveClock(
      vsync: this,
      pl: _pl,
      onTick: () => _pos.value = _pl.livePosition,
      onReport: () => _pos.value = _pl.livePosition,
    );
  }

  @override
  void dispose() {
    _clock.dispose();
    _pos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Duration>(
        valueListenable: _pos,
        builder: (c, p, _) => widget.builder(c, p),
      );
}

/// Tells the builder which lyric line is being sung. Rebuilds ONLY when the
/// line changes (checked on every frame), so the line changes exactly on time.
class LiveLyricLine extends StatefulWidget {
  const LiveLyricLine({
    super.key,
    required this.parsed,
    required this.builder,
    this.leadMs = 80,
  });

  final ParsedLyrics parsed;
  final int leadMs;
  final Widget Function(BuildContext context, int index) builder;

  @override
  State<LiveLyricLine> createState() => _LiveLyricLineState();
}

class _LiveLyricLineState extends State<LiveLyricLine>
    with SingleTickerProviderStateMixin {
  late final PlayerController _pl;
  late final LiveClock _clock;
  int _i = -1;

  int _compute() =>
      widget.parsed.activeIndex(_pl.livePosition.inMilliseconds + widget.leadMs);

  void _check() {
    if (!mounted) return;
    final i = _compute();
    if (i != _i) setState(() => _i = i);
  }

  @override
  void initState() {
    super.initState();
    _pl = context.read<PlayerController>();
    _i = _compute();
    _clock = LiveClock(vsync: this, pl: _pl, onTick: _check, onReport: _check);
  }

  @override
  void didUpdateWidget(covariant LiveLyricLine old) {
    super.didUpdateWidget(old);
    if (old.parsed != widget.parsed) _i = _compute();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _i);
}
