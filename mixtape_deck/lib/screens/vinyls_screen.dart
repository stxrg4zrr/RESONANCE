import 'dart:async';
import 'now_playing_screen.dart';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import '../widgets/rotate_icon.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';

import '../art_color.dart';
import '../library_store.dart';
import '../models.dart';
import '../player_controller.dart';
import '../widgets/cover_image.dart';
import '../widgets/fade_route.dart';
import 'album_screen.dart';
import 'now_playing_screen.dart' show showQueueSheet;
import 'settings_screen.dart';
import 'vinyl_intro.dart';
import 'vinyl_landscape.dart';
import 'vinyl_style.dart';

/// Vinyls: record player driven by the app's own player.
class VinylsScreen extends StatefulWidget {
  const VinylsScreen({super.key, this.fromPlayer = false});

  /// Opened from the player screen: going to the song just goes back.
  final bool fromPlayer;
  @override
  State<VinylsScreen> createState() => _VinylsScreenState();
}

class _VinylsScreenState extends State<VinylsScreen>
    with TickerProviderStateMixin {
  final _angle = ValueNotifier<double>(0);
  final _arm = ValueNotifier<double>(_parked);
  static const _parked = -.02;
  // Needle on the first groove (song start) and next to the label (song end).
  static const _outer = .22, _inner = .60;
  double? _drag; // arm angle while the finger holds the head
  double? _swipe; // how far the finger has pulled the record sideways
  late final AnimationController _slide; // record's sideways position
  bool _swapping = false; // one record is leaving and the next coming in
  bool _holdDisc = false; // the leaving record keeps its old look
  Widget? _platter; // the record as last drawn
  int _discGen = 0;
  String? _discTrack; // song and queue position the platter was built for
  int _discIndex = -1;
  DateTime _quietUntil = DateTime(0); // no swap right after picking an album
  bool _heldArm = false; // finger resting long on the needle head
  bool? _want; // play state asked for, until the native player confirms
  String? _trackId;
  Duration _liftUntil = Duration.zero;
  bool _controls = true;
  final _look = VinylLook();
  VinylPanel _panel = VinylPanel.none;
  bool _sideways = false;
  bool _sleeved = false; // record tucked into its sleeve
  Color _accent = const Color(0xFF4A4A4A);
  List<Color>? _theme; // kept while the next cover's colors are being read

  int get _shownStyle => _look.style > 0 ? _look.style : 1 + (_trackId?.hashCode.abs() ?? 0) % 6;
  bool _stack = false, _coach = false, _dropped = false;
  Album? _reveal, _tutorial;

  int _warmed = 0; // album count the library sleeves were loaded for

  /// Loads the sleeves the library opens on, one at a time in the background,
  /// so they are already there when it is opened.
  Future<void> _warmLibrary() async {
    final all = _albums;
    // The endless stack starts at the first album, with the last ones above it.
    final open = all.length <= 40 ? all : [...all.take(32), ...all.skip(all.length - 8)];
    for (final a in open) {
      if (!mounted) return;
      await warmSleeve(context, a);
    }
  }

  List<Album> get _albums => context
      .read<LibraryStore>()
      .allAlbums
      .where((a) => !a.hidden && a.tracks.isNotEmpty)
      .toList();

  Box<String>? get _prefs => Hive.isBoxOpen('prefs') ? Hive.box<String>('prefs') : null;
  bool get _firstRun => _prefs?.get('vinylsIntroDone') == null;
  Timer? _hide, _wantTimeout;
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _stack = _firstRun && _albums.isNotEmpty;
    _look.load(_prefs);
    _slide = AnimationController.unbounded(vsync: this);
    _armHide();
    _ticker = createTicker((now) {
      final dt = (now - _last).inMicroseconds / 1e6;
      _last = now;
      final pc = context.read<PlayerController>();
      if (pc.playing) _angle.value = (_angle.value + dt * 35 * pi / 180) % (2 * pi);
      final id = pc.current?.track.id;
      if (id != _trackId) {
        if (_trackId != null) {
          // Landscape waits for the new record to slide out of its sleeve.
          final wide = MediaQuery.of(context).orientation == Orientation.landscape;
          _liftUntil = now + Duration(milliseconds: wide ? 1100 : 600);
        }
        _trackId = id;
      }
      if (_drag != null) {
        _arm.value = _drag!;
        return;
      }
      if (_want == pc.playing) _want = null;
      final d = pc.duration?.inMilliseconds ?? 0;
      final p = d > 0 ? (pc.livePosition.inMilliseconds / d).clamp(0.0, 1.0) : 0.0;
      final on = id != null && (_want ?? pc.playing) && now >= _liftUntil && !_swapping;
      final target = on ? _outer + p * (_inner - _outer) : _parked;
      _arm.value += (target - _arm.value) * (dt * 12).clamp(0.0, 1.0);
    })..start();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _wantTimeout?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (_sideways) SystemChrome.setPreferredOrientations([]);
    _ticker.dispose();
    _slide.dispose();
    _angle.dispose();
    _arm.dispose();
    super.dispose();
  }

  void _show(bool controls) {
    setState(() => _controls = controls);
    SystemChrome.setEnabledSystemUIMode(
        controls ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);
    _armHide();
  }

  void _armHide() {
    _hide?.cancel();
    if (_controls) {
      _hide = Timer(const Duration(seconds: 4), () {
        if (mounted && _drag == null && !_stack && _tutorial == null && !_coach && _panel == VinylPanel.none) {
          _show(false);
        }
      });
    }
  }

  void _openPanel(VinylPanel p) {
    setState(() => _panel = p);
    _hide?.cancel();
    if (p == VinylPanel.none) _armHide();
  }

  void _lookChanged() {
    _look.save(_prefs);
    setState(() {});
  }

  /// The pick animation and the first-run tutorial are drawn for an upright
  /// phone. Sideways they are skipped: the record starts playing right away.
  void _finishIntroSideways(PlayerController pc) {
    if (!mounted || (_reveal == null && _tutorial == null && !_coach)) return;
    final album = _reveal ?? (_dropped ? null : _tutorial);
    if (_tutorial != null || _coach) _prefs?.put('vinylsIntroDone', '1');
    setState(() {
      _reveal = null;
      _tutorial = null;
      _coach = false;
    });
    if (album != null) pc.playAlbum(album, 0);
    _armHide();
  }

  void _rotate() {
    _sideways = !_sideways;
    SystemChrome.setPreferredOrientations(_sideways
        ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
        : [DeviceOrientation.portraitUp]);
    _armHide();
  }

  Widget _armLayer(double s, [bool plate = false]) => ValueListenableBuilder<double>(
        valueListenable: _arm,
        builder: (_, a, __) => CustomPaint(painter: ArmPainter(a, s, tone: _look.arm, glow: _look.ledColor, plateOnly: plate)),
      );

  static Offset _head(double a) => Offset(305 - 320 * sin(a), 117 + 320 * cos(a));

  void _dragTo(Offset local, double s) => _dragFromPivot(local / s - const Offset(305, 117));

  void _dragFromPivot(Offset v) => _drag = atan2(-v.dx, v.dy).clamp(_parked, .62).toDouble();

  /// Record swiped: left = next song, right = previous.
  void _swipeEnd(PlayerController pc, double velocity) {
    final dx = _swipe;
    if (dx == null) return;
    _swipe = null;
    _armHide();
    final s = MediaQuery.of(context).size.width / 360;
    final forward = dx < -70 * s || (velocity < -400 && dx < 0);
    final back = dx > 70 * s || (velocity > 400 && dx > 0);
    if (pc.current != null && (forward || back)) {
      _swapRecord(forward, s, waitWhile: pc.current!.track.id);
      forward ? pc.next() : pc.previous();
    } else {
      _springBack();
    }
  }

  void _springBack() => _slide.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);

  /// Called on every build: starts the record swap whenever the song changed,
  /// no matter how (buttons, notification, end of song, queue).
  void _watchSong(PlayerController pc, bool mayAnimate) {
    final id = pc.current?.track.id;
    final old = _discTrack, oldIndex = _discIndex, index = pc.index;
    _discTrack = id;
    _discIndex = index;
    if (id == old || old == null || id == null) return;
    // A swipe already started the swap; a record on its way out stays on course.
    if (_holdDisc || !mayAnimate || _platter == null || DateTime.now().isBefore(_quietUntil)) return;
    final last = pc.queue.length - 1;
    // Wrapping around the queue still counts as the direction that was pressed.
    final back = (index < oldIndex && !(index == 0 && oldIndex == last)) ||
        (oldIndex == 0 && index == last && last > 1);
    _swapping = _holdDisc = true; // before this build draws the record
    final s = MediaQuery.of(context).size.width / 360;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _swapRecord(!back, s);
    });
  }

  /// The needle lifts, the record glides off and the new one comes in from the
  /// other side. [waitWhile] is the swiped song, until the player moves on.
  Future<void> _swapRecord(bool forward, double s, {String? waitWhile}) async {
    // Distances that take the whole record (and its shadow) off the screen.
    final offLeft = -360 * s, offRight = 500 * s;
    final out = forward ? offLeft : offRight;
    _swapping = _holdDisc = true;
    // A record already dragged part of the way has less far to go.
    final part = ((out - _slide.value).abs() / out.abs()).clamp(.4, 1.0);
    await _slide.animateTo(out, duration: Duration(milliseconds: (300 * part).round()), curve: Curves.easeInCubic);
    if (!mounted) return;
    final pc = context.read<PlayerController>();
    // "Previous" can also just restart the song, so never wait for long.
    for (var i = 0; i < 8 && waitWhile != null && mounted && pc.current?.track.id == waitWhile; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!mounted) return;
    // Read the new cover while the platter is empty, so the label doesn't pop in.
    final cover = pc.current?.album.coverPath;
    if (cover != null && File(cover).existsSync()) {
      await precacheImage(ResizeImage(FileImage(File(cover)), width: 600), context, onError: (_, __) {});
    }
    await Future<void>.delayed(const Duration(milliseconds: 90));
    if (!mounted) return;
    _slide.value = forward ? offRight : offLeft;
    setState(() {
      _holdDisc = false;
      _discGen++;
    });
    await _slide.animateTo(0, duration: const Duration(milliseconds: 520), curve: Curves.easeOutQuart);
    if (mounted) _swapping = false; // the needle comes back down
  }

  Widget _disc(String? cover, bool loaded, double s) {
    if (_holdDisc && _platter != null) return _platter!;
    return _platter = KeyedSubtree(key: ValueKey(_discGen), child: RepaintBoundary(child: _record(cover, loaded, s)));
  }

  /// Plays or pauses at once, so the needle doesn't wait for the native player.
  void _setPlaying(PlayerController pc, bool on) {
    _want = on;
    _wantTimeout?.cancel();
    _wantTimeout = Timer(const Duration(seconds: 2), () => _want = null);
    pc.toggle();
  }

  /// Tap on the record's center label: show this song in the player.
  void _openPlayer(PlayerController pc) {
    if (pc.current == null) return;
    if (widget.fromPlayer) {
      Navigator.of(context).pop();
    } else {
      openNowPlaying(context);
    }
  }

  void _centerTap(PlayerController pc) {
    if (pc.current == null) return;
    _setPlaying(pc, !(_want ?? pc.playing));
    _armHide();
  }

  void _release(PlayerController pc) {
    final a = _drag;
    if (a == null) return;
    _drag = null;
    _armHide();
    final on = a >= _outer - .03; // over the record
    final first = _tutorial;
    if (first != null && !_dropped) {
      if (on) {
        setState(() => _dropped = true);
        pc.playAlbum(first, 0);
      }
      return;
    }
    if (pc.current == null) return; // nothing to play: springs back
    final length = pc.duration;
    if (on && length != null) {
      // Closer to the label = later in the song. Stop just short of the end.
      pc.seek(length * ((a - _outer) / (_inner - _outer)).clamp(0.0, .995).toDouble());
    }
    if (on != pc.playing) _setPlaying(pc, on);
  }

  @override
  Widget build(BuildContext context) {
    final pc = context.watch<PlayerController>();
    final ref = pc.current;
    final teaching = _tutorial != null;
    final cover = (teaching && !_dropped ? _tutorial : ref?.album)?.coverPath ?? _reveal?.coverPath;
    final libraryOpen = _stack && !_firstRun;
    _watchSong(pc,
        !teaching && !_stack && _reveal == null && !_sleeved && MediaQuery.of(context).orientation == Orientation.portrait);
    final albumCount = context.watch<LibraryStore>().allAlbums.length;
    if (albumCount != _warmed) {
      _warmed = albumCount;
      WidgetsBinding.instance.addPostFrameCallback((_) => _warmLibrary());
    }
    beigeSecondOf(cover).then((c) {
      if (mounted && c != _look.beigeInk) setState(() => _look.beigeInk = c);
    });
    return PopScope(
      canPop: !libraryOpen && _panel == VinylPanel.none,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_panel != VinylPanel.none) {
          _openPanel(VinylPanel.none);
        } else {
          setState(() => _stack = false);
          _armHide();
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        color: const Color(0xFF0D0D0D),
        child: FutureBuilder<Color?>(
          future: ArtColor.of(cover),
          initialData: ArtColor.cached(cover),
          builder: (context, snap) {
            final base = snap.data ?? const Color(0xFF4A4A4A);
            _accent = base;
            final plain = _look.plainBg;
            // Cover theme: flat colors picked from the art, never the picture itself.
            _theme = ArtColor.cachedTheme(cover) ?? (cover == null ? null : _theme);
            final theme = _theme ?? ArtColor.themeFrom([base, base, base]);
            final bottom = plain ?? theme[2];
            final ink = bottom.computeLuminance() > .4 ? Colors.black : Colors.white;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 600),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: plain != null ? [plain, plain, plain, plain] : theme,
                  stops: const [0, .36, .72, 1],
                ),
              ),
              child: Stack(fit: StackFit.expand, children: [
                LayoutBuilder(builder: (context, box) {
                if (box.maxWidth > box.maxHeight && !_stack) {
                  if (teaching || _coach || _reveal != null) {
                    WidgetsBinding.instance.addPostFrameCallback((_) => _finishIntroSideways(pc));
                  }
                  return Stack(fit: StackFit.expand, children: [VinylLandscape(
                    pc: pc,
                    angle: _angle,
                    onTap: () => _show(!_controls),
                    labelColor: HSLColor.fromColor(base)
                        .withSaturation(HSLColor.fromColor(base).saturation < .08 ? 0 : .8)
                        .withLightness(.58)
                        .toColor(),
                    disc: vinylDisc(_look, ref != null, _shownStyle, base),
                    shine: ref != null ? shineFor(_shownStyle, _look) : null,
                    needle: _arm,
                    onCenter: () => _centerTap(pc),
                    onLabel: () => _openPlayer(pc),
                    onNeedleDrag: _dragFromPivot,
                    onNeedleDrop: () => _release(pc),
                    arm: _armLayer,
                  ),
                    ..._landscapeControls(pc, cover, box, ink),
                  ]);
                }
                final s = min(box.maxWidth / 360, box.maxHeight / 780);
                return Stack(children: [
                  // The platform sits first, so the record spins over it.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                          opacity: _sleeved ? 0 : 1,
                          duration: const Duration(milliseconds: 300),
                          child: RepaintBoundary(child: _armLayer(s, true))),
                    ),
                  ),
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeInOutCubic,
                    left: ((_sleeved ? 180 : 97) - 214) * s,
                    top: ((_sleeved ? 440 : 278) - 214) * s,
                    width: 428 * s,
                    height: 428 * s,
                    child: AnimatedScale(
                      scale: _sleeved ? .7 : 1,
                      duration: const Duration(milliseconds: 600),
                      curve: Curves.easeInOutCubic,
                      child: AnimatedBuilder(
                        animation: _slide,
                        builder: (_, child) => Transform.translate(offset: Offset(_slide.value, 0), child: child),
                        child: _disc(cover, ref != null || teaching, s),
                      ),
                    ),
                  ),
                  if (cover != null && File(cover).existsSync())
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 600),
                      curve: Curves.easeInOutCubic,
                      left: 25 * s,
                      top: (_sleeved ? 140 : -460) * s,
                      width: 310 * s,
                      height: 310 * s,
                      child: AnimatedRotation(
                        turns: _sleeved ? -.008 : .06,
                        duration: const Duration(milliseconds: 600),
                        curve: Curves.easeOutBack,
                        // Hidden unless sleeved, so no corner peeks in at the top.
                        child: AnimatedOpacity(
                          opacity: _sleeved ? 1 : 0,
                          duration: const Duration(milliseconds: 600),
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                                boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 14)]),
                            child: Image.file(File(cover), fit: BoxFit.cover, cacheWidth: 900),
                          ),
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: teaching
                          ? null
                          : (d) {
                              final p = d.localPosition / s;
                              if (!_sleeved && (p - _head(_arm.value)).distance < 60) {
                                _centerTap(pc); // press on the needle = pause / play
                              } else if (_panel == VinylPanel.none && _sleeved && const Rect.fromLTWH(25, 140, 310, 450).contains(p)) {
                                setState(() => _sleeved = false);
                              } else if (_panel == VinylPanel.none && !_sleeved && (p - const Offset(97, 278)).distance < 100) {
                                _openPlayer(pc);
                              } else {
                                _panel == VinylPanel.none ? _show(!_controls) : _openPanel(VinylPanel.none);
                              }
                            },
                      onLongPressStart: teaching
                          ? null
                          : (d) {
                              _heldArm = !_sleeved && (d.localPosition / s - _head(_arm.value)).distance < 60;
                              if (_heldArm) return;
                              if (_panel == VinylPanel.none && !_sleeved && cover != null &&
                                  (d.localPosition / s - const Offset(97, 278)).distance < 100) {
                                setState(() => _sleeved = true);
                              }
                            },
                      // A long hold on the needle can still drag it, or press it.
                      onLongPressMoveUpdate: (d) {
                        if (_heldArm && (_drag != null || d.offsetFromOrigin.distance > 6)) _dragTo(d.localPosition, s);
                      },
                      onLongPressEnd: (_) {
                        if (!_heldArm) return;
                        _heldArm = false;
                        _drag != null ? _release(pc) : _centerTap(pc);
                      },
                      onPanStart: (d) {
                        if (_sleeved) return;
                        final p = d.localPosition / s;
                        if ((p - _head(_arm.value)).distance < 60) {
                          _dragTo(d.localPosition, s);
                        } else if (!teaching && !_swapping && (p - const Offset(97, 278)).distance < 214) {
                          _slide.stop();
                          _swipe = _slide.value;
                        }
                      },
                      onPanUpdate: (d) {
                        if (_drag != null) {
                          _dragTo(d.localPosition, s);
                        } else if (_swipe != null) {
                          _slide.value = _swipe = _swipe! + d.delta.dx;
                        }
                      },
                      onPanEnd: (d) {
                        _release(pc);
                        _swipeEnd(pc, d.velocity.pixelsPerSecond.dx);
                      },
                      onPanCancel: () {
                        _release(pc);
                        if (_swipe != null) {
                          _swipe = null;
                          _springBack();
                        }
                      },
                      child: AnimatedOpacity(
                          opacity: _sleeved ? 0 : 1,
                          duration: const Duration(milliseconds: 300),
                          child: RepaintBoundary(child: _armLayer(s))),
                    ),
                  ),
                  if (!teaching) Positioned(
                    left: 30 * s,
                    right: 30 * s,
                    top: 560 * s,
                    child: _behindPanel(AnimatedSwitcher(
                      duration: const Duration(milliseconds: 400),
                      layoutBuilder: (cur, old) => Stack(children: [...old, if (cur != null) cur]),
                      child: Column(key: ValueKey(ref?.track.id), crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(ref?.track.title ?? 'Nothing playing',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: ink, fontSize: 20 * s, fontWeight: FontWeight.bold)),
                      Text(ref?.album.artist ?? 'Pick an album to start',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: ink.withOpacity(.75), fontSize: 15 * s)),
                    ])),
                  )),
                  if (teaching)
                    Positioned(
                      left: 20 * s,
                      right: 20 * s,
                      bottom: 40 * s,
                      child: Column(children: [
                        Text(
                          _dropped
                              ? 'A fresh way to browse, play, and enjoy your music with RESONANCE.'
                              : 'Gently move the tonearm onto the record to start the music.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: ink, fontSize: 18 * s, fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 16 * s),
                        SizedBox(
                          width: 320 * s,
                          height: 48 * s,
                          child: _dropped
                              ? FilledButton(
                                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                                  onPressed: () => setState(() {
                                    _tutorial = null;
                                    _coach = true;
                                  }),
                                  child: const Text('Continue', style: TextStyle(fontWeight: FontWeight.bold)),
                                )
                              : null,
                        ),
                      ]),
                    ),
                  if (!teaching) Positioned.fill(
                    child: _behindPanel(AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: _controls
                          ? _dock(pc, cover, s)
                          : Stack(key: const ValueKey('hard'), children: [
                  for (final b in [
                    (30.0, null, 'PLAY', pc.toggle),
                    (188.0, Icons.skip_previous, null, pc.previous),
                    (268.0, Icons.skip_next, null, pc.next),
                  ])
                    Positioned(
                      left: b.$1 * s,
                      top: 710 * s,
                      child: _HardButton(s: s, icon: b.$2, label: b.$3, ink: ink, color: armColors[_look.arm.clamp(0, 2)], onTap: b.$4),
                    ),
                            ]),
                    ),
                  )),
                  if (!teaching && _sleeved && cover != null && _panel == VinylPanel.none)
                    Positioned(
                      left: 25 * s,
                      top: 140 * s,
                      width: 310 * s,
                      height: 440 * s,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _sleeved = false),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: AnimatedSwitcher(
                      duration: _panelTime,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeOutCubic,
                      layoutBuilder: (cur, old) => Stack(
                          alignment: Alignment.bottomCenter,
                          fit: StackFit.passthrough,
                          children: [...old, if (cur != null) cur]),
                      transitionBuilder: (child, anim) => vinylPanelMotion(child, anim, s),
                      child: _openedPanel(),
                    ),
                  ),
                  if (_stack)
                    Positioned.fill(
                      child: VinylStack(
                        albums: _albums,
                        headline: _firstRun,
                        onPick: (a) => setState(() {
                          _stack = false;
                          _reveal = a;
                          if (_firstRun) {
                            _tutorial = a;
                            _dropped = false;
                            pc.pause();
                          }
                        }),
                      ),
                    ),
                  if (_reveal != null)
                    Positioned.fill(
                      child: VinylReveal(
                        album: _reveal!,
                        record: _record(_reveal!.coverPath, true, s),
                        onDone: () {
                          final a = _reveal!;
                          setState(() => _reveal = null);
                          // The reveal already brought this record in.
                          _quietUntil = DateTime.now().add(const Duration(milliseconds: 1500));
                          if (_tutorial == null) pc.playAlbum(a, 0);
                          _armHide();
                        },
                      ),
                    ),
                  if (_coach)
                    Positioned.fill(
                      child: VinylCoach(onDone: () {
                        _prefs?.put('vinylsIntroDone', '1');
                        setState(() => _coach = false);
                        _show(true);
                      }),
                    ),
                ]);
              })]),
            );
          },
        ),
      ),
      ),
    );
  }

  static const _panelTime = Duration(milliseconds: 350);

  /// Title and dock: fade out in place while a panel is open.
  Widget _behindPanel(Widget child) => IgnorePointer(
        ignoring: _panel != VinylPanel.none,
        child: AnimatedOpacity(
          opacity: _panel == VinylPanel.none ? 1 : 0,
          duration: _panelTime,
          curve: Curves.easeOut,
          child: child,
        ),
      );

  Widget _dock(PlayerController pc, String? cover, double s) {
    final tone = armColors[_look.arm.clamp(0, 2)];
    final fg = _look.arm == 0 ? Colors.black : Colors.white;
    final glass = _look.arm == 0 ? Colors.white70 : tone.withOpacity(.55);
    Widget round(Widget child, VoidCallback f, {double size = 42, double? radius}) => GestureDetector(
          onTap: f,
          child: Container(
            width: size * s,
            height: size * s,
            alignment: Alignment.center,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: glass, borderRadius: BorderRadius.circular((radius ?? size / 2) * s)),
            // The rim is painted over the child. As part of [decoration] it would
            // shrink the child and leave a gap around a cover.
            foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular((radius ?? size / 2) * s),
                border: Border.all(color: Colors.white24)),
            child: child,
          ),
        );
    Widget btn(IconData i, VoidCallback f) =>
        IconButton(onPressed: f, icon: Icon(i, color: fg, size: 24 * s));
    return Stack(key: const ValueKey('dock'), children: [
      Positioned(
        top: MediaQuery.of(context).padding.top + 8,
        right: 16 * s,
        child: Row(children: [
          round(RotateIcon(color: fg, size: 22 * s), _rotate),
          SizedBox(width: 10 * s),
          round(Icon(Icons.hexagon_outlined, color: fg, size: 22 * s), () {
            Navigator.of(context).push(fadePageRoute<void>((_) => const SettingsScreen()));
          }),
        ]),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 28 * s,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openPanel(VinylPanel.style),
            child: SizedBox(
              width: 38 * s,
              height: 48 * s,
              child: Center(child: _styleButton(32 * s)),
            ),
          ),
          SizedBox(width: 8 * s),
          Container(
            width: 200 * s,
            height: 52 * s,
            decoration: BoxDecoration(
              color: glass,
              borderRadius: BorderRadius.circular(26 * s),
              border: Border.all(color: Colors.white24),
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              btn(Icons.album, () {
                if (_albums.isNotEmpty) {
                  setState(() => _stack = true);
                  _hide?.cancel();
                }
              }),
              GestureDetector(
                onTap: () {
                  pc.toggle();
                  _armHide();
                },
                child: Container(
                  padding: EdgeInsets.all(6 * s),
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(20 * s)),
                  child: Row(children: [
                    ValueListenableBuilder<double>(
                      valueListenable: _angle,
                      builder: (_, a, child) => Transform.rotate(angle: a, child: child),
                      child: ClipOval(
                        child: SizedBox.square(
                          dimension: 28 * s,
                          child: CoverImage(path: cover, cacheWidth: 100),
                        ),
                      ),
                    ),
                    SizedBox(width: 6 * s),
                    Icon(pc.playing ? Icons.pause : Icons.play_arrow, color: fg, size: 22 * s),
                  ]),
                ),
              ),
              btn(Icons.queue_music, () => showQueueSheet(context)),
            ]),
          ),
          SizedBox(width: 8 * s),
          round(SizedBox.expand(child: CoverImage(path: cover, cacheWidth: 120)), () {
            final album = pc.current?.album;
            if (album == null) return;
            _armHide();
            Navigator.of(context).push(fadeRoute<void>((_) => AlbumScreen(album: album)));
          }),
        ]),
      ),
    ]);
  }

  /// Every button of the upright screen, arranged for a sideways phone:
  /// rotate and settings on top, the dock down the right side, the record
  /// style bottom left and the album bottom right. Panels open bottom left.
  List<Widget> _landscapeControls(PlayerController pc, String? cover, BoxConstraints box, Color ink) {
    final u = box.maxHeight / 360;
    // The sideways menu keeps one frosted look, whatever the arm color.
    BoxDecoration frost(double r, [Color fill = const Color(0x1A8C8C8C)]) => BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(r * u),
        border: Border.all(color: const Color(0x1FFFFFFF), width: 1.6 * u));
    Widget tap(Widget child, VoidCallback f, {double w = 42, double h = 40}) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _armHide();
            f();
          },
          child: SizedBox(width: w * u, height: h * u, child: Center(child: child)),
        );
    Widget round(Widget child, VoidCallback f) => Container(
        clipBehavior: Clip.antiAlias, decoration: frost(21.5), child: tap(child, f, w: 43, h: 43));
    Widget glyph(_MenuGlyph g, [Color color = Colors.white]) =>
        CustomPaint(size: Size.square(24 * u), painter: _MenuIconPainter(g, color, u));
    const dim = Color(0x73FFFFFF);
    final open = _panel != VinylPanel.none;
    return [
      IgnorePointer(
        ignoring: !_controls || open,
        child: AnimatedOpacity(
          opacity: _controls && !open ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(8 * u, 10 * u, 24 * u, 10 * u),
              child: Stack(children: [
                Positioned(
                  top: 0,
                  right: 6 * u,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    round(glyph(_MenuGlyph.rotate), _rotate),
                    SizedBox(width: 11 * u),
                    round(glyph(_MenuGlyph.settings), () {
                      Navigator.of(context).push(fadePageRoute<void>((_) => const SettingsScreen()));
                    }),
                  ]),
                ),
                // The dock only gets the room between the corner buttons (46.2
                // tall with their rims, plus a gap) and shrinks on short screens.
                Positioned(
                  top: 54 * u,
                  bottom: 54 * u,
                  right: 0,
                  width: 55 * u,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Container(
                    width: 55 * u,
                    height: 196 * u,
                    decoration: frost(27.5),
                    child: Stack(alignment: Alignment.topCenter, children: [
                      Positioned(
                        top: 7 * u,
                        child: tap(glyph(_MenuGlyph.library, dim), () {
                          if (_albums.isEmpty) return;
                          setState(() => _stack = true);
                          _hide?.cancel();
                        }, h: 44),
                      ),
                      Positioned(
                        top: 53.5 * u,
                        child: Container(
                          width: 43 * u,
                          height: 86 * u,
                          decoration: frost(21.5, const Color(0x14FFFFFF)),
                          child: FittedBox(
                            child: Column(children: [
                              tap(
                                  ClipOval(
                                      child: SizedBox.square(
                                          dimension: 27 * u, child: CoverImage(path: cover, cacheWidth: 100))),
                                  pc.toggle,
                                  w: 43,
                                  h: 43),
                              tap(
                                  Icon(pc.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                      color: Colors.white, size: 32 * u),
                                  pc.toggle,
                                  w: 43,
                                  h: 43),
                            ]),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 141 * u,
                        child: tap(glyph(_MenuGlyph.queue, dim), () => showQueueSheet(context), h: 44),
                      ),
                    ]),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: tap(_styleButton(34 * u), () => _openPanel(VinylPanel.style), h: 42),
                ),
                Positioned(
                  bottom: 0,
                  right: 6 * u,
                  child: round(
                      ClipRRect(
                          borderRadius: BorderRadius.circular(5 * u),
                          child: SizedBox.square(dimension: 24 * u, child: CoverImage(path: cover, cacheWidth: 120))),
                      () {
                    final album = pc.current?.album;
                    if (album == null) return;
                    Navigator.of(context).push(fadeRoute<void>((_) => AlbumScreen(album: album)));
                  }),
                ),
              ]),
            ),
          ),
        ),
      ),
      // Always in the tree, so that a panel can animate out as well as in.
      Positioned(
        left: 24 * u,
        top: 0,
        bottom: 0,
        width: min(box.maxWidth * .48, 420.0),
        // The upright screen's motion: rise, grow and come into focus.
        child: AnimatedSwitcher(
          duration: _panelTime,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeOutCubic,
          layoutBuilder: (cur, old) => Stack(fit: StackFit.expand, children: [...old, if (cur != null) cur]),
          transitionBuilder: (child, anim) => vinylPanelMotion(child, anim, u),
          child: KeyedSubtree(
            key: ValueKey(_panel),
            // Shrinks a panel that is taller than the sideways screen.
            child: open
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(width: 400, child: _openedPanel()),
                  )
                : const SizedBox.expand(),
          ),
        ),
      ),
    ];
  }

  Widget _openedPanel() => switch (_panel) {
        VinylPanel.none => const SizedBox.shrink(key: ValueKey(VinylPanel.none)),
        VinylPanel.style => VinylStylePanel(
            key: const ValueKey(VinylPanel.style),
            look: _look,
            accent: _accent,
            onChanged: _lookChanged,
            onTheme: () => _openPanel(VinylPanel.theme),
            onClose: () => _openPanel(VinylPanel.none),
          ),
        VinylPanel.theme => VinylThemePanel(
            key: const ValueKey(VinylPanel.theme),
            look: _look,
            onChanged: _lookChanged,
            onClose: () => _openPanel(VinylPanel.none),
          ),
      };

  /// The selected record (built-in or custom) rising into a tile.
  Widget _styleButton(double w) {
    final radius = BorderRadius.circular(w * .28);
    final shine = shineFor(_shownStyle, _look);
    return Container(
      width: w,
      height: w,
      foregroundDecoration: BoxDecoration(borderRadius: radius, border: Border.all(color: const Color(0x48FFFFFF), width: w * .05)),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _StyleButton(_accent))),
          Positioned(
            left: w * .01,
            top: w * .32,
            width: w * .98,
            height: w * .98,
            child: Stack(fit: StackFit.expand, children: [
              vinylDisc(_look, true, _shownStyle, _accent),
              if (shine != null) Image(image: shine),
              Center(
                child: Container(
                  width: w * .12,
                  height: w * .12,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0x33FFFFFF), width: w * .023)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _textLabel(double s) {
    final ref = context.read<PlayerController>().current;
    final ink = songColor(_look.labelText, _accent);
    Widget line(String v, double size) => SizedBox(
        width: 120 * s,
        child: Text(v, maxLines: 1, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: ink, fontSize: size * s, fontWeight: FontWeight.bold)));
    return CustomPaint(
      foregroundPainter: _LabelRim(ink),
      child: ColoredBox(
        color: songColor(_look.labelBg, _accent),
        child: SizedBox.expand(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          line(ref?.track.title ?? '', 17),
          SizedBox(height: 18 * s),
          CircleAvatar(radius: 4 * s, backgroundColor: Colors.grey),
          SizedBox(height: 18 * s),
          line(ref?.album.artist ?? '', 12),
        ])),
      ),
    );
  }

  Widget _record(String? cover, bool loaded, double s) {
    final hasCover = cover != null && File(cover).existsSync();
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 30 * s, offset: Offset(0, 10 * s), blurStyle: _shownStyle == 9 && _look.clear ? BlurStyle.outer : BlurStyle.normal)],
      ),
      // Glare stays still while the record turns under it.
      foregroundDecoration: !loaded
          ? null
          : shineFor(_shownStyle, _look) != null
          ? BoxDecoration(image: DecorationImage(image: shineFor(_shownStyle, _look)!, fit: BoxFit.fill))
          : const ShapeDecoration(
        shape: _RingShape(), // the shine stops at the label
        gradient: SweepGradient(colors: [
          Color(0x00FFFFFF), Color(0x00FFFFFF), Color(0x26FFFFFF), Color(0x00FFFFFF), Color(0x00FFFFFF),
          Color(0x00FFFFFF), Color(0x26FFFFFF), Color(0x00FFFFFF), Color(0x00FFFFFF),
        ]),
      ),
      child: ValueListenableBuilder<double>(
        valueListenable: _angle,
        builder: (_, a, child) => Transform.rotate(angle: a, child: child),
        child: RepaintBoundary(
          child: Stack(fit: StackFit.expand, children: [
            vinylDisc(_look, loaded, _shownStyle, _accent),
            Center(
              child: !loaded
                  ? const SizedBox.shrink() // the spindle is part of the platter
                  : AnimatedSwitcher(
                      duration: const Duration(milliseconds: 400),
                      child: ClipOval(
                      key: ValueKey('$cover $_shownStyle ${_look.textLabel} ${_look.coverAlways}'),
                      child: SizedBox.square(
                        dimension: 193 * s,
                        child: _shownStyle == 9 && !_look.coverAlways && _look.textLabel
                            ? _textLabel(s)
                            : _shownStyle == 9 && !_look.coverAlways && File(_look.labelImage ?? '').existsSync()
                            ? Image.file(File(_look.labelImage!), fit: BoxFit.cover)
                            : hasCover
                            ? Image.file(File(cover), fit: BoxFit.cover, cacheWidth: 600, gaplessPlayback: true)
                            : ColoredBox(
                                color: const Color(0xFF222222),
                                child: Center(
                                  child: Text('RESONANCE\n33 1/3 RPM',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Colors.white70, fontSize: 14 * s)),
                                ),
                              ),
                      ),
                    )),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The tile behind the record-style button, in the song's color.
class _StyleButton extends CustomPainter {
  const _StyleButton(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final box = Offset.zero & size;
    final tile = RRect.fromRectAndRadius(box, Radius.circular(w * .28));
    // The song's color, kept deep and rich whatever the cover looks like.
    final hsl = HSLColor.fromColor(color);
    final glow = hsl.withSaturation((hsl.saturation * 1.3).clamp(0.0, .7)).withLightness(.39).toColor();
    canvas.save();
    canvas.clipRRect(tile);
    canvas.drawRRect(
        tile,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(0, -.45),
            radius: .68,
            colors: [glow, Color.lerp(glow, Colors.black, .4)!, Color.lerp(glow, Colors.black, .75)!],
            stops: const [0, .5, 1],
          ).createShader(box));

    canvas.restore();
  }

  @override
  bool shouldRepaint(_StyleButton old) => old.color != color;
}

class _HardButton extends StatefulWidget {
  const _HardButton({required this.s, this.icon, this.label, required this.ink, required this.color, required this.onTap});
  final Color color;
  final double s;
  final IconData? icon;
  final String? label;
  final Color ink;
  final VoidCallback onTap;
  @override
  State<_HardButton> createState() => _HardButtonState();
}

class _HardButtonState extends State<_HardButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      child: SizedBox(
        width: 62 * s,
        child: Column(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            width: 58 * s,
            height: 27 * s,
            transform: Matrix4.translationValues(0, _down ? 3 * s : 0, 0),
            decoration: BoxDecoration(
              color: widget.color,
              borderRadius: BorderRadius.circular(14 * s),
              boxShadow: [BoxShadow(color: Colors.black54, blurRadius: _down ? 2 : 8, offset: Offset(0, _down ? 1 : 4))],
            ),
          ),
          SizedBox(height: 10 * s),
          widget.icon != null
              ? Icon(widget.icon, color: widget.ink, size: 20 * s)
              : Text(widget.label!, style: TextStyle(color: widget.ink, fontSize: 10 * s)),
        ]),
      ),
    );
  }
}

/// Coloured edge, curved fine print and a barcode on the text label.
class _LabelRim extends CustomPainter {
  const _LabelRim(this.ink);
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.translate(r, r);
    canvas.drawCircle(Offset.zero, r - r * .012, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * .024
      ..color = ink);
    const words = ['RESONANCE VINYL', '33 1/3 RPM', 'STEREO', 'SIDE A', 'ALL RIGHTS RESERVED'];
    for (final word in words) {
      canvas.save();
      var x = 0.0;
      for (final ch in word.split('')) {
        final t = TextPainter(text: TextSpan(text: ch, style: TextStyle(color: ink, fontSize: r * .055)), textDirection: TextDirection.ltr)..layout();
        canvas.save();
        canvas.rotate(x / (r * .9));
        t.paint(canvas, Offset(0, -r * .93));
        canvas.restore();
        x += t.width;
      }
      canvas.restore();
      canvas.rotate(2 * pi / words.length);
    }
    var x = -r * .17;
    for (var i = 0; i < 18; i++) {
      final w = r * (i % 3 == 0 ? .016 : .008);
      canvas.drawRect(Rect.fromLTWH(x, r * .66, w, r * .12), Paint()..color = ink);
      x += w + r * .009;
    }
  }

  @override
  bool shouldRepaint(_LabelRim old) => old.ink != ink;
}

/// The record without its center label (193 of its 428 across).
class _RingShape extends ShapeBorder {
  const _RingShape();
  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()
    ..fillType = PathFillType.evenOdd
    ..addOval(rect)
    ..addOval(Rect.fromCircle(center: rect.center, radius: rect.shortestSide / 2 * 193 / 428));
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}
  @override
  ShapeBorder scale(double t) => this;
}

enum _MenuGlyph { rotate, settings, library, queue }

/// The outline icons of the sideways menu, drawn on a 3 px = 1 dp grid.
class _MenuIconPainter extends CustomPainter {
  const _MenuIconPainter(this.glyph, this.color, this.u);
  final _MenuGlyph glyph;
  final Color color;
  final double u;

  @override
  void paint(Canvas canvas, Size size) {
    Paint pen(Color c, [double width = 5.5]) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = c;
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(u / 3);
    final p = pen(color);
    Path shape(List<double> v) {
      final path = Path()..moveTo(v[0], v[1]);
      for (var i = 2; i < v.length; i += 2) {
        path.lineTo(v[i], v[i + 1]);
      }
      return path;
    }

    switch (glyph) {
      case _MenuGlyph.rotate:
        // Faded phone behind, solid one in front, turn mark above.
        canvas.save();
        canvas.clipRect(const Rect.fromLTRB(5, -30, 34, 34));
        canvas.drawRRect(RRect.fromLTRBR(-12, -1, 27, 27, const Radius.circular(8)),
            pen(color.withOpacity(.4), 6.5));
        canvas.restore();
        canvas.drawRRect(RRect.fromLTRBR(-27, -27, 1, 27, const Radius.circular(9)), pen(color, 6.5));
        canvas.drawPath(
            Path()
              ..moveTo(12, -15)
              ..lineTo(12, -26)
              ..quadraticBezierTo(25, -25, 27, -11),
            pen(color, 6.5));
      case _MenuGlyph.settings:
        canvas.drawPath(shape([0, -29, 26, -14, 26, 15, 0, 30, -26, 15, -26, -14])..close(), pen(color, 6.5));
        canvas.drawCircle(Offset.zero, 7, pen(color, 6.5));
      case _MenuGlyph.library:
        canvas.drawPath(shape([-24, -27, -24, 28]), p);
        canvas.drawPath(shape([-11, -27, -11, 28]), p);
        canvas.drawPath(shape([3, -27, 26, -20, 26, 21, 3, 28])..close(), p);
      case _MenuGlyph.queue:
        canvas.drawPath(shape([-28, -25, 24, -25]), p);
        canvas.drawPath(shape([-28, -9, 2, -9]), p);
        canvas.drawPath(shape([-28, 7, -7, 7]), p);
        canvas.drawPath(shape([-28, 23, -7, 23]), p);
        canvas.drawCircle(const Offset(12, 18), 7, p);
        canvas.drawPath(shape([19, 18, 19, -8, 28, 0]), p);
    }
  }

  @override
  bool shouldRepaint(_MenuIconPainter old) => old.glyph != glyph || old.color != color || old.u != u;
}
