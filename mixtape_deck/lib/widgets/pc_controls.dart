import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_keys.dart';
import '../desktop_split.dart';
import '../player_controller.dart';
import '../screens/now_playing_screen.dart';
import '../theme.dart';
import 'bottom_deck.dart' show shuffleWholeLibrary;
import 'cover_image.dart';
import 'eat_tape.dart';

/// Bumped by Ctrl+F; the home screen opens its search box.
final ValueNotifier<int> pcSearch = ValueNotifier<int>(0);

/// Bumped by Esc on the main screen to close the search box.
final ValueNotifier<int> pcCloseSearch = ValueNotifier<int>(0);

/// Esc / mouse back: leave the top screen or dialog, else close tape and search.
void pcBack() {
  final nav = navKey.currentState;
  if (nav != null && nav.canPop()) {
    nav.maybePop();
  } else if (splitAlbum.value != null) {
    splitAlbum.value = null;
  } else {
    pcCloseSearch.value++;
  }
}

/// Marks the screens that have the PC player bar under them.
class PcBarScope extends InheritedWidget {
  const PcBarScope({super.key, required super.child});
  static bool of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<PcBarScope>() != null;
  @override
  bool updateShouldNotify(PcBarScope old) => false;
}

/// Keyboard: Space, arrows, Ctrl+arrows, Ctrl+F, Ctrl+O.
bool pcKey(BuildContext context, KeyEvent e) {
  if (e is! KeyDownEvent) return false;
  if (e.logicalKey == LogicalKeyboardKey.escape) {
    pcBack();
    return true;
  }
  // Never steal keys while the person is typing.
  if (FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() != null) {
    return false;
  }
  final pl = context.read<PlayerController>();
  final ctrl = HardwareKeyboard.instance.isControlPressed;
  final k = e.logicalKey;
  void jump(int s) {
    var to = pl.livePosition + Duration(seconds: s);
    if (to.isNegative) to = Duration.zero;
    pl.seek(to);
  }

  if (k == LogicalKeyboardKey.space) {
    pl.toggle();
  } else if (k == LogicalKeyboardKey.arrowRight) {
    ctrl ? pl.next() : jump(5);
  } else if (k == LogicalKeyboardKey.arrowLeft) {
    ctrl ? pl.previous() : jump(-5);
  } else if (ctrl && k == LogicalKeyboardKey.arrowUp) {
    pl.setVolume(pl.volume + 0.05);
  } else if (ctrl && k == LogicalKeyboardKey.arrowDown) {
    pl.setVolume(pl.volume - 0.05);
  } else if (k == LogicalKeyboardKey.keyM) {
    pl.toggleMute();
  } else if (ctrl && k == LogicalKeyboardKey.keyF) {
    pcSearch.value++;
  } else if (ctrl && k == LogicalKeyboardKey.keyO) {
    eatTape(context);
  } else {
    return false;
  }
  return true;
}

String _t(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Full-width player along the bottom of the PC window.
class PcPlayerBar extends StatelessWidget {
  const PcPlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    final r = pl.current;
    Widget btn(IconData i, String tip, VoidCallback f, [double size = 26]) =>
        IconButton(icon: Icon(i, size: size), tooltip: tip, onPressed: f);
    return Material(
      color: const Color(0xFF101010),
      child: SizedBox(
        height: 88,
        child: Row(
          children: [
            const SizedBox(width: 14),
            Expanded(
              flex: 3,
              child: InkWell(
                onTap: r == null ? null : () => openNowPlaying(context),
                child: Row(
                  children: [
                    SizedBox(width: 56, height: 56,
                        child: CoverImage(path: r?.album.coverPath, cacheWidth: 140)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        r == null ? 'Nothing playing' : '${r.track.title}\n${r.album.artist}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 5,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      btn(Icons.shuffle, 'Shuffle library', () => shuffleWholeLibrary(context), 20),
                      btn(Icons.skip_previous, 'Previous (Ctrl+Left)', pl.previous),
                      btn(pl.playing ? Icons.pause_circle : Icons.play_circle,
                          'Play / pause (Space)', pl.toggle, 36),
                      btn(Icons.skip_next, 'Next (Ctrl+Right)', pl.next),
                    ],
                  ),
                  const _Seek(),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: Listener(
                onPointerSignal: (e) {
                  if (e is PointerScrollEvent) {
                    pl.setVolume(pl.volume - e.scrollDelta.dy.sign * 0.05);
                  }
                },
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    btn(pl.volume == 0 ? Icons.volume_off : Icons.volume_up,
                        'Mute (M)', pl.toggleMute, 20),
                    Flexible(
                      child: SizedBox(
                        width: 140,
                        child: Slider(
                            activeColor: kChipOrange,
                            value: pl.volume,
                            onChanged: pl.setVolume),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Seek extends StatefulWidget {
  const _Seek();

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    return StreamBuilder<Duration>(
      stream: pl.positionStream,
      builder: (context, snap) {
        final total = pl.duration ?? Duration.zero;
        final max = total.inMilliseconds > 0 ? total.inMilliseconds.toDouble() : 1.0;
        final v = (_drag ?? (snap.data?.inMilliseconds ?? 0).toDouble())
            .clamp(0.0, max)
            .toDouble();
        return Row(
          children: [
            Text(_t(Duration(milliseconds: v.round())), style: const TextStyle(fontSize: 11)),
            Expanded(
              child: SizedBox(
                height: 24,
                child: Slider(
                  activeColor: kChipOrange,
                  max: max,
                  value: v,
                  onChanged: pl.current == null ? null : (x) => setState(() => _drag = x),
                  onChangeEnd: (x) {
                    pl.seek(Duration(milliseconds: x.round()));
                    setState(() => _drag = null);
                  },
                ),
              ),
            ),
            Text(_t(total), style: const TextStyle(fontSize: 11)),
          ],
        );
      },
    );
  }
}
