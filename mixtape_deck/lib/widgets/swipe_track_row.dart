import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../theme.dart';

enum _Mode { idle, snap, next, del }

const Color _kDeleteRed = Color(0xFFC63B42);

/// Shows only the part of its child between [l] and [r].
class _RevealClip extends CustomClipper<Rect> {
  const _RevealClip(this.l, this.r);
  final double l;
  final double r;
  @override
  Rect getClip(Size s) => Rect.fromLTRB(l, 0, r, s.height);
  @override
  bool shouldReclip(_RevealClip o) => o.l != l || o.r != r;
}

/// A song row of a playlist with two swipes:
///
///  * swipe LEFT  = remove from the playlist. The row fades away from its
///    right edge to its left edge in one smooth sweep, then the gap closes.
///  * swipe RIGHT = "play next". The row springs back like a rubber band while
///    a bright wave and a skip icon race across it.
///
/// While [enabled] is false (selection mode) the row does not swipe.
class SwipeTrackRow extends StatefulWidget {
  const SwipeTrackRow({
    super.key,
    required this.child,
    required this.enabled,
    required this.canDelete,
    required this.onDelete,
    required this.onPlayNext,
  });

  final Widget child;
  final bool enabled;
  final bool canDelete;

  /// Called after the fade + collapse animation is over.
  final VoidCallback onDelete;

  /// Called the moment the swipe is accepted.
  final VoidCallback onPlayNext;

  @override
  State<SwipeTrackRow> createState() => _SwipeTrackRowState();
}

class _SwipeTrackRowState extends State<SwipeTrackRow>
    with TickerProviderStateMixin {
  static const double _threshold = 96;

  late final AnimationController _anim = AnimationController(vsync: this);
  late final AnimationController _collapse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 260));
  late final Animation<double> _size = ReverseAnimation(_collapse);

  _Mode _mode = _Mode.idle;
  double _dx = 0; // where the row was when the finger lifted / is now
  bool _dragging = false;

  bool get _busy => _mode == _Mode.next || _mode == _Mode.del;

  @override
  void initState() {
    super.initState();
    _anim.addStatusListener(_onStatus);
  }

  @override
  void dispose() {
    _anim.dispose();
    _collapse.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus s) {
    if (s != AnimationStatus.completed || !mounted) return;
    if (_mode == _Mode.del) {
      _collapse.forward().whenComplete(() {
        if (mounted) widget.onDelete();
      });
    } else if (_mode == _Mode.snap || _mode == _Mode.next) {
      setState(() {
        _mode = _Mode.idle;
        _dx = 0;
      });
    }
  }

  /// Horizontal position of the row right now.
  double get _offset {
    final t = _anim.value;
    switch (_mode) {
      case _Mode.idle:
        return _dx;
      case _Mode.snap:
        return _dx * (1 - Curves.easeOutCubic.transform(t));
      case _Mode.next:
        // rubber band: flies back and wobbles a little past the start
        return _dx * (1 - Curves.elasticOut.transform(t));
      case _Mode.del:
        return _dx * (1 - Curves.easeOut.transform(math.min(1.0, t * 1.6)));
    }
  }

  void _run(_Mode m, int ms) {
    setState(() => _mode = m);
    _anim.duration = Duration(milliseconds: ms);
    _anim.forward(from: 0);
  }

  void _start(DragStartDetails d) {
    if (_busy || !widget.enabled) return;
    final cur = _offset;
    _anim.stop();
    setState(() {
      _mode = _Mode.idle;
      _dx = cur;
      _dragging = true;
    });
  }

  void _update(DragUpdateDetails d) {
    if (!_dragging) return;
    final w = context.size?.width ?? 360;
    final lim = w * 0.7;
    setState(() {
      _dx = (_dx + d.delta.dx)
          .clamp(widget.canDelete ? -lim : 0.0, lim)
          .toDouble();
    });
  }

  void _end(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final v = d.primaryVelocity ?? 0;
    if (_dx > _threshold || (_dx > 24 && v > 900)) {
      HapticFeedback.mediumImpact();
      widget.onPlayNext();
      _run(_Mode.next, 900);
    } else if (widget.canDelete &&
        (_dx < -_threshold || (_dx < -24 && v < -900))) {
      HapticFeedback.lightImpact();
      _run(_Mode.del, 650);
    } else {
      _run(_Mode.snap, 220);
    }
  }

  void _cancel() {
    if (!_dragging) return;
    _dragging = false;
    _run(_Mode.snap, 220);
  }

  // The row fades to nothing from its right edge to its left edge.
  Widget _fadeToLeft(Widget child, double t) {
    const feather = 0.4;
    final p = t * (1 + feather);
    final a = (1 - p).clamp(0.0, 1.0).toDouble();
    final b = (1 - p + feather).clamp(0.0, 1.0).toDouble();
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) => LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: const [
          Colors.white,
          Colors.white,
          Color(0x00FFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: [0.0, a, b, 1.0],
      ).createShader(r),
      child: child,
    );
  }

  Widget _sweep(double w, double t, Color accent) {
    final e = Curves.easeInOutCubic.transform(t);
    final bandW = w * 0.42;
    final glow = (150 * (1 - t)).round().clamp(0, 255);
    return Stack(
      children: [
        Positioned(
          left: -bandW + (w + bandW) * e,
          top: 0,
          bottom: 0,
          width: bandW,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  accent.withAlpha(0),
                  accent.withAlpha(glow),
                  accent.withAlpha(0),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 6 + (w - 50) * e,
          top: 0,
          bottom: 0,
          child: Center(
            child: Opacity(
              opacity: math.sin(math.pi * t).clamp(0.0, 1.0).toDouble(),
              child: Transform.scale(
                scale: 0.8 + 0.6 * math.sin(math.pi * t),
                child:
                    const Icon(Icons.skip_next_rounded, color: Colors.white, size: 34),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = Accent.picked;
    final handlers = widget.enabled;
    return AnimatedBuilder(
      animation: Listenable.merge([_anim, _collapse]),
      builder: (context, _) {
        final off = _offset;
        final t = _anim.value;
        final bgAlpha = _mode == _Mode.next
            ? (1 - t)
            : (_mode == _Mode.del ? (1 - t * 3).clamp(0.0, 1.0).toDouble() : 1.0);

        Widget row = Transform.translate(offset: Offset(off, 0), child: widget.child);
        if (_mode == _Mode.del) {
          row = _fadeToLeft(row, Curves.easeInOut.transform(t));
        }

        final body = LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth.isFinite ? c.maxWidth : 360.0;
          final p = (off.abs() / _threshold).clamp(0.0, 1.0).toDouble();
          return ClipRect(
            child: Stack(
              children: [
                // "play next" panel, uncovered as the row moves right
                if (off > 1)
                  Positioned.fill(
                    child: ClipRect(
                      clipper: _RevealClip(0, off),
                      child: Opacity(
                        opacity: bgAlpha,
                        child: Container(
                          color: accent,
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.only(left: 22),
                          child: Transform.scale(
                            scale: 0.6 + 0.5 * p,
                            child: Icon(Icons.skip_next_rounded,
                                color: Colors.white.withValues(alpha: 0.4 + 0.6 * p),
                                size: 32),
                          ),
                        ),
                      ),
                    ),
                  ),
                // "remove" panel, uncovered as the row moves left. Never during
                // "play next": its rubber-band overshoots slightly to the left
                // and used to flash this red panel.
                if (off < -1 && _mode != _Mode.next)
                  Positioned.fill(
                    child: ClipRect(
                      clipper: _RevealClip(w + off, w),
                      child: Opacity(
                        opacity: bgAlpha,
                        child: Container(
                          color: _kDeleteRed,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 22),
                          child: Transform.scale(
                            scale: 0.6 + 0.5 * p,
                            child: Icon(Icons.delete_rounded,
                                color: Colors.white.withValues(alpha: 0.4 + 0.6 * p),
                                size: 30),
                          ),
                        ),
                      ),
                    ),
                  ),
                row,
                if (_mode == _Mode.next)
                  Positioned.fill(child: IgnorePointer(child: _sweep(w, t, accent))),
              ],
            ),
          );
        });

        return SizeTransition(
          sizeFactor: _size,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: handlers ? _start : null,
            onHorizontalDragUpdate: handlers ? _update : null,
            onHorizontalDragEnd: handlers ? _end : null,
            onHorizontalDragCancel: handlers ? _cancel : null,
            child: body,
          ),
        );
      },
    );
  }
}

/// The round selection mark that slides in left of the cover.
class SelectCircle extends StatelessWidget {
  const SelectCircle({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = Accent.picked;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? c : Colors.transparent,
        border: Border.all(color: selected ? c : Colors.white54, width: 2),
      ),
      child: selected
          ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
          : null,
    );
  }
}

/// Bottom bar of selection mode: "Delete", "Add to" and "Export".
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.onAddTo,
    required this.onExport,
    this.onDelete,
  });

  final VoidCallback onAddTo;
  final VoidCallback onExport;

  /// null = no delete button (automatic playlists).
  final VoidCallback? onDelete;

  Widget _btn(IconData icon, String label, Color color, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 60,
          decoration: BoxDecoration(
            color: const Color(0xF2000000),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          // shrinks instead of overflowing on narrow phones / large text
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 24),
                const SizedBox(width: 8),
                Text(label,
                    style: TextStyle(
                        fontFamily: kPoppins,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        builder: (context, v, child) => Opacity(
          opacity: v,
          child: Transform.translate(offset: Offset(0, (1 - v) * 30), child: child),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: Row(
            children: [
              if (onDelete != null) ...[
                _btn(Icons.delete_outline_rounded, 'Delete', Colors.redAccent,
                    onDelete!),
                const SizedBox(width: 8),
              ],
              _btn(Icons.playlist_add_rounded, 'Add to', Colors.white, onAddTo),
              const SizedBox(width: 8),
              _btn(Icons.folder_zip_outlined, 'Export', Colors.white, onExport),
            ],
          ),
        ),
      ),
    );
  }
}
