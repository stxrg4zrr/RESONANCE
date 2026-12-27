import 'package:flutter/material.dart';

/// Wrap a tappable song row with this to remove the grey press tint / ripple.
/// (The tint was painted on the screen's Material, underneath the colored
/// glow, so it showed on the black area but not on the glow - now it never
/// shows anywhere.) Taps, long-presses and the blue "now playing" title color
/// are not affected.
class NoPressTint extends StatelessWidget {
  const NoPressTint({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
      ),
      child: child,
    );
  }
}
