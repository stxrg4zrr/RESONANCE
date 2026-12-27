import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'screens/album_screen.dart';
import 'screens/home_screen.dart';
import 'widgets/pc_controls.dart';
import 'widgets/fade_route.dart';

/// PC only: the tape shown in the big right-hand pane (null = Tapes full screen).
final ValueNotifier<Album?> splitAlbum = ValueNotifier<Album?>(null);

void openTape(BuildContext context, Album album) {
  if (Platform.isWindows) {
    splitAlbum.value = album;
  } else {
    Navigator.of(context).push(fadeRoute<void>((_) => AlbumScreen(album: album)));
  }
}

class DesktopSplit extends StatefulWidget {
  const DesktopSplit({super.key});

  @override
  State<DesktopSplit> createState() => _DesktopSplitState();
}

class _DesktopSplitState extends State<DesktopSplit> {
  KeyEventResult _key(KeyEvent e) => mounted && pcKey(context, e)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
          color: Colors.black,
          child: Column(
            children: [
              Expanded(
                child: PcBarScope(
                  child: LayoutBuilder(
                    builder: (context, c) => ValueListenableBuilder<Album?>(
                      valueListenable: splitAlbum,
                      builder: (context, album, _) => _Panes(album: album, size: c.biggest),
                    ),
                  ),
                ),
              ),
              const PcPlayerBar(),
            ],
          ),
    );
  }
}

class _Panes extends StatefulWidget {
  const _Panes({required this.album, required this.size});
  final Album? album;
  final Size size;

  @override
  State<_Panes> createState() => _PanesState();
}

class _PanesState extends State<_Panes> {
  Album? _last; // stays on screen while the pane slides away
  double _side = 380; // drag the divider to change

  @override
  Widget build(BuildContext context) {
    _last = widget.album ?? _last;
    final w = widget.size.width, h = widget.size.height;
    final side = math.max(260.0, math.min(_side, w * 0.5));
    Widget sized(double width, Widget child) => ClipRect(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: Size(width, h)),
            child: child,
          ),
        );
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: widget.album == null ? 0 : 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeInOutCubic,
      builder: (context, t, _) {
        final left = w - (w - side) * t;
        return Stack(
          children: [
            Positioned(
              left: 0, top: 0, bottom: 0, width: left,
              child: sized(left, const HomeScreen()),
            ),
            if (_last != null && t > 0)
              Positioned(
                left: left + 2, top: 0, bottom: 0, width: w - side - 2,
                child: sized(
                  w - side - 2,
                  Navigator(
                    key: ValueKey(_last!.id),
                    observers: [_CloseObserver()],
                    onGenerateInitialRoutes: (_, __) => [
                      PageRouteBuilder<void>(
                          pageBuilder: (_, __, ___) => const SizedBox()),
                      fadeRoute<void>((_) => AlbumScreen(album: _last!)),
                    ],
                  ),
                ),
              ),
            if (t == 1)
              Positioned(
                left: left - 4, top: 0, bottom: 0, width: 10,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (d) => setState(
                        () => _side = (side + d.delta.dx).clamp(260.0, math.max(260.0, w * 0.5))),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The tape page's back button (or deleting the tape) closes the right pane.
class _CloseObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute?.isFirst ?? false) splitAlbum.value = null;
  }
}
