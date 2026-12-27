import 'package:flutter/material.dart';

import 'dithered_background.dart';

/// Timing measured from the reference video (~320 ms in, ~280 ms out), slowed down by 50%.
const Duration kFadeIn = Duration(milliseconds: 480);
const Duration kFadeOut = Duration(milliseconds: 420);

/// Route used to open a tape / playlist. The route itself does NOT animate:
/// [DetailShell] fades the page content while the bottom deck stays put and
/// its "+" morphs into "..." (and back when leaving), like the reference video.
Route<T> fadeRoute<T>(WidgetBuilder builder) {
  return PageRouteBuilder<T>(
    transitionDuration: kFadeIn,
    reverseTransitionDuration: kFadeOut,
    pageBuilder: (context, animation, secondary) => builder(context),
    transitionsBuilder: (context, animation, secondary, child) => child,
  );
}

/// The route's own 0..1 animation (1 when not inside an animated route).
Animation<double> routeProgress(BuildContext context) {
  return ModalRoute.of(context)?.animation ?? const AlwaysStoppedAnimation<double>(1.0);
}

/// Page frame for tape / playlist screens: the gradient + [body] cross-fade
/// in and out; [deck] (the bottom bar) is drawn on top and never fades.
class DetailShell extends StatelessWidget {
  const DetailShell({super.key, required this.body, required this.deck});

  final Widget body;
  final Widget deck;

  @override
  Widget build(BuildContext context) {
    final fade = routeProgress(context).drive(CurveTween(curve: Curves.easeInOut));
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: FadeTransition(
              opacity: fade,
              child: DitheredBackground(
                child: Scaffold(
                  backgroundColor: Colors.transparent,
                  body: SafeArea(bottom: false, child: body),
                ),
              ),
            ),
          ),
          Positioned(left: 0, right: 0, bottom: 0, child: deck),
        ],
      ),
    );
  }
}

/// A real cross-fade between two full screens (media player, video player).
/// Same timing and curve as the other screens of the app, in AND out - the
/// screen never slides or falls.
Route<T> fadePageRoute<T>(WidgetBuilder builder) {
  return PageRouteBuilder<T>(
    transitionDuration: kFadeIn,
    reverseTransitionDuration: kFadeOut,
    pageBuilder: (context, animation, secondary) => builder(context),
    transitionsBuilder: (context, animation, secondary, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeInOut),
      child: child,
    ),
  );
}
