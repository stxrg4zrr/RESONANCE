import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../theme.dart';

/// SPIN of the "+" button (measured frame by frame from the Tape Eater video).
/// The button turns 135 degrees (3/8 of a turn) clockwise when opening - very
/// fast at first, then braking hard - and the same 135 degrees back
/// (counter-clockwise) when closing. It ends looking like an "X" in a diamond.
/// Flutter's easeOutQuint over 250 ms matches the video to about 1 degree.
/// Bigger duration = slower spin.
const Duration kFabSpinDuration = Duration(milliseconds: 250);
const Curve kFabSpinCurve = Curves.easeOutQuint;
const double kFabSpinTurns = 0.375; // 135 degrees

/// FADE of the two menu pills (in and out, in place). Separate from the spin.
const Duration kFabAnimDuration = Duration(milliseconds: 400);
const Curve kFabAnimCurve = Curves.easeInOut;

/// Tiny vibration used by the "+" button (when pressed) and the menu items.
enum FabHaptic { none, selection, light }

/// Default vibration. Use [FabHaptic.light] for a slightly stronger tick, or
/// [FabHaptic.none] to turn it off.
const FabHaptic kFabHaptic = FabHaptic.selection;

void fabHaptic([FabHaptic kind = kFabHaptic]) {
  switch (kind) {
    case FabHaptic.none:
      break;
    case FabHaptic.selection:
      HapticFeedback.selectionClick();
    case FabHaptic.light:
      HapticFeedback.lightImpact();
  }
}

/// Pill fill, measured from the Tape Eater screenshot: flat #111111 at ~95%
/// opacity (so text behind a pill shows through very faintly), no border, no
/// shadow.
const Color _kPill = Color(0xF2111111);

/// The action menu of the "+" button: two pills (Import Files on top, Create
/// Playlist below it) that FADE in and out IN PLACE - they never slide, rise
/// or fall. Like the Tape Eater screenshot there is NO dimming of the screen
/// (the list stays at full brightness; the only "tint" you see is the pills
/// being 95% opaque). Want a real dim? Pass [scrimColor], e.g.
/// `Color(0x33000000)`; it fades in and out together with the pills.
/// Tapping anywhere outside the pills closes the menu.
///
/// This widget only draws the pills. The "+" button itself stays in the bottom
/// deck ([BottomDeck.fabOpen] turns it into the "X") and spins with
/// [kFabSpinDuration] / [kFabSpinCurve]; the pills fade with
/// [kFabAnimDuration] / [kFabAnimCurve].
///
/// Place it inside a [Stack] that fills the screen, ABOVE the page content and
/// BELOW the bottom deck:
///
/// ```dart
/// Positioned.fill(
///   child: ExpandableFabMenu(
///     isOpen: _fabOpen,
///     bottom: bottomInset + 82,
///     onClose: () => setState(() => _fabOpen = false),
///     onImportFiles: () => eatTape(context),
///     onCreatePlaylist: () => showCreatePlaylistSheet(context),
///   ),
/// ),
/// ```
class ExpandableFabMenu extends StatefulWidget {
  const ExpandableFabMenu({
    super.key,
    required this.isOpen,
    required this.onClose,
    this.onImportFiles,
    this.onCreatePlaylist,
    this.importEnabled = true,
    this.duration = kFabAnimDuration,
    this.curve = kFabAnimCurve,
    this.haptic = kFabHaptic,
    this.dismissOnBackdropTap = true,
    this.scrimColor = Colors.transparent,
    this.right = 10,
    this.bottom = 82,
    this.itemSpacing = 12,
    this.importRadius = 15,
    this.playlistRadius = 15,
  });

  /// Whether the menu is expanded. The parent owns this flag.
  final bool isOpen;

  /// Called when the menu wants to close (tap outside, or after an item tap).
  final VoidCallback onClose;

  final VoidCallback? onImportFiles;
  final VoidCallback? onCreatePlaylist;

  /// false = "Import Files" is greyed out and does nothing (an import is
  /// already running).
  final bool importEnabled;

  /// Length of the fade in / fade out.
  final Duration duration;
  final Curve curve;

  /// Tiny vibration when a menu item is tapped.
  final FabHaptic haptic;

  /// Tapping outside the pills closes the menu.
  final bool dismissOnBackdropTap;

  /// Optional dimming over the screen behind the pills (fades with them).
  /// Transparent = none, exactly like the reference screenshot.
  final Color scrimColor;

  /// Distance of the pills from the right edge / bottom of the stack.
  final double right;
  final double bottom;
  final double itemSpacing;

  /// Corner radius of "Import Files" and "Create Playlist" (both 15 in the
  /// screenshot; use 999 on [importRadius] for a full capsule).
  final double importRadius;
  final double playlistRadius;

  @override
  State<ExpandableFabMenu> createState() => _ExpandableFabMenuState();
}

class _ExpandableFabMenuState extends State<ExpandableFabMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late CurvedAnimation _fade;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.isOpen ? 1 : 0,
    );
    _fade = CurvedAnimation(parent: _c, curve: widget.curve);
  }

  @override
  void didUpdateWidget(ExpandableFabMenu old) {
    super.didUpdateWidget(old);
    if (old.duration != widget.duration) _c.duration = widget.duration;
    if (old.curve != widget.curve) {
      _fade.dispose();
      _fade = CurvedAnimation(parent: _c, curve: widget.curve);
    }
    if (old.isOpen != widget.isOpen) {
      widget.isOpen ? _c.forward() : _c.reverse();
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }

  void _select(VoidCallback? cb) {
    fabHaptic(widget.haptic);
    widget.onClose();
    cb?.call();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        // Fully closed: draw nothing and let touches through.
        if (_c.isDismissed && !widget.isOpen) return const SizedBox.shrink();
        return child!;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Catcher for taps outside the pills (+ the optional scrim).
          IgnorePointer(
            ignoring: !widget.isOpen || !widget.dismissOnBackdropTap,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onClose,
              child: FadeTransition(
                opacity: _fade,
                child: ColoredBox(color: widget.scrimColor),
              ),
            ),
          ),
          Positioned(
            right: widget.right,
            bottom: widget.bottom,
            child: IgnorePointer(
              ignoring: !widget.isOpen,
              // Pure fade, in place: nothing moves.
              child: FadeTransition(
                opacity: _fade,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _FabPill(
                      icon: Icons.audio_file_rounded,
                      label: 'Import Files',
                      radius: widget.importRadius,
                      enabled: widget.importEnabled,
                      onTap: () => _select(widget.onImportFiles),
                    ),
                    SizedBox(height: widget.itemSpacing),
                    _FabPill(
                      icon: Icons.playlist_add_rounded,
                      label: 'Create Playlist',
                      radius: widget.playlistRadius,
                      onTap: () => _select(widget.onCreatePlaylist),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One pill of the menu: flat dark surface (#111111, 95% opaque), left icon and
/// a one-line white label. No border, no shadow.
class _FabPill extends StatelessWidget {
  const _FabPill({
    required this.icon,
    required this.label,
    required this.radius,
    required this.onTap,
    this.enabled = true,
  });

  final bool enabled;
  final IconData icon;
  final String label;
  final double radius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _kPill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        splashColor: Colors.white12,
        highlightColor: Colors.transparent,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 24, color: enabled ? Colors.white : Colors.white38),
                const SizedBox(width: 12),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style:  TextStyle(
                    fontFamily: kPoppins,
                    fontSize: 14.3,
                    color: enabled ? Colors.white : Colors.white38,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
