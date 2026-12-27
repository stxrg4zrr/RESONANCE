import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../player_controller.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/alphabet_bar.dart';
import '../widgets/cover_image.dart';
import '../widgets/fade_route.dart';
import '../widgets/sort_menu.dart';
import 'artist_screen.dart';

const double _rowH = 72;
const double _pinnedBlock = 120; // 30 gap + 90 tiles
const double _headerWithPinned = 90;
const double _headerNoPinned = 76;

void openArtist(BuildContext context, ArtistGroup g) {
  Navigator.of(context).push(fadeRoute<void>((_) => ArtistScreen(artistKey: g.key)));
}

/// Same look as the Tapes tab, but every row is an artist. The cover of an
/// artist is the cover of the first tape inside it.
class ArtistsTab extends StatefulWidget {
  const ArtistsTab({super.key});

  @override
  State<ArtistsTab> createState() => _ArtistsTabState();
}

class _ArtistsTabState extends State<ArtistsTab> {
  final ScrollController _sc = ScrollController();
  final ValueNotifier<bool> _barVisible = ValueNotifier<bool>(false);
  Timer? _hideTimer;
  bool _dragging = false;
  String? _bubble;

  @override
  void dispose() {
    _hideTimer?.cancel();
    _sc.dispose();
    _barVisible.dispose();
    super.dispose();
  }

  void _showBar() {
    _hideTimer?.cancel();
    if (!_barVisible.value) _barVisible.value = true;
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 1100), () {
      if (!_dragging) _barVisible.value = false;
    });
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollStartNotification || n is ScrollUpdateNotification) {
      _showBar();
      _scheduleHide();
    } else if (n is ScrollEndNotification) {
      _scheduleHide();
    }
    return false;
  }

  void _jump(String letter, List<ArtistGroup> list, bool hasPinned) {
    _dragging = true;
    _showBar();
    if (_bubble != letter) setState(() => _bubble = letter);
    if (list.isEmpty || !_sc.hasClients) return;
    final target = letter == '#' ? 0 : letter.codeUnitAt(0) - 64;
    var best = 0;
    var bestD = 1 << 30;
    for (var i = 0; i < list.length; i++) {
      final l = letterOf(list[i].name);
      final code = l == '#' ? 0 : l.codeUnitAt(0) - 64;
      final d = (code - target).abs();
      if (d < bestD) {
        bestD = d;
        best = i;
        if (d == 0) break;
      }
    }
    final double base =
        hasPinned ? (_pinnedBlock + _headerWithPinned) : _headerNoPinned;
    _sc.jumpTo(math.min(base + best * _rowH, _sc.position.maxScrollExtent));
  }

  void _showSort(BuildContext anchor, LibraryStore store) {
    showSortMenu(
      anchor,
      labels: const ['Artist', 'Recently Added', 'Number of tapes'],
      selected: store.artistSortMode,
      descending: store.artistSortDesc,
      onPick: (i) => store.setArtistSort(mode: i),
      onDirection: (d) => store.setArtistSort(desc: d),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final artists = store.artists;
    final pinned = store.pinnedArtists;
    final hasPinned = pinned.isNotEmpty;

    if (store.count == 0) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Your deck is empty.\nTap + and pick a .zip mixtape.',
            textAlign: TextAlign.center,
            style: TextStyle(color: kMuted, fontSize: 16, height: 1.6),
          ),
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: CustomScrollView(
              controller: _sc,
              slivers: [
                if (hasPinned)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: _pinnedBlock,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 30),
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          itemCount: pinned.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 12),
                          itemBuilder: (_, i) => _PinnedArtistTile(group: pinned[i]),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: hasPinned ? _headerWithPinned : _headerNoPinned,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(11, hasPinned ? 20.5 : 10, 12, 0),
                      child: SizedBox(
                        height: 48,
                        child: Row(
                          children: [
                            const Text('All',
                                style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.white)),
                            const Spacer(),
                            Builder(
                              builder: (btn) => IconButton(
                                icon: const Icon(Icons.filter_list_rounded),
                                onPressed: () => _showSort(btn, store),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (artists.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(
                        child: Text('No artists match.', style: TextStyle(color: kMuted)),
                      ),
                    ),
                  )
                else
                  SliverFixedExtentList(
                    itemExtent: _rowH,
                    delegate: SliverChildBuilderDelegate(
                      (c, i) => ArtistRow(key: ValueKey<String>(artists[i].key), group: artists[i]),
                      childCount: artists.length,
                      findChildIndexCallback: (key) {
                        if (key is! ValueKey<String>) return null;
                        final idx = artists.indexWhere((a) => a.key == key.value);
                        return idx < 0 ? null : idx;
                      },
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: Center(
                      child: Text(
                        '${artists.length} Artists | ${store.count} Tapes',
                        style: TextStyle(color: kChipOrange, fontSize: 17),
                      ),
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 110)),
              ],
            ),
          ),
        ),
        if (artists.length > 1 && store.artistSortMode == 0)
          Positioned(
            right: 8,
            top: 0,
            bottom: 110,
            child: ValueListenableBuilder<bool>(
              valueListenable: _barVisible,
              builder: (context, visible, child) => IgnorePointer(
                ignoring: !visible,
                child: AnimatedOpacity(
                  opacity: visible ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: child,
                ),
              ),
              child: AlphabetBar(
                onLetter: (l) => _jump(l, artists, hasPinned),
                onEnd: () {
                  _dragging = false;
                  _scheduleHide();
                  if (mounted) setState(() => _bubble = null);
                },
              ),
            ),
          ),
        if (_bubble != null)
          Center(
            child: Container(
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0xE6262626),
                shape: BoxShape.circle,
              ),
              child: Text(_bubble!,
                  style: TextStyle(
                      fontSize: 30, fontWeight: FontWeight.w800, color: kChipOrange)),
            ),
          ),
      ],
    );
  }
}

/// Long-press menu of an artist.
void showArtistMenu(BuildContext context, ArtistGroup g) {
  final store = context.read<LibraryStore>();
  final player = context.read<PlayerController>();
  final refs = store.tracksOfArtist(g);
  Widget tile(IconData icon, String text, VoidCallback onTap, {Color? color}) =>
      ListTile(
        leading: Icon(icon, color: color ?? kOrange),
        title: Text(text),
        onTap: onTap,
      );
  showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          tile(g.pinned ? Icons.push_pin_outlined : Icons.push_pin,
              g.pinned ? 'Unpin' : 'Pin to top', () {
            Navigator.pop(sheet);
            store.toggleArtistPin(g.key);
          }),
          if (refs.isNotEmpty) ...[
            tile(Icons.play_arrow_rounded, 'Play', () {
              Navigator.pop(sheet);
              player.playQueue(refs, 0);
            }),
            tile(Icons.shuffle_rounded, 'Shuffle', () {
              Navigator.pop(sheet);
              player.playQueue(refs, 0, shuffleOn: true);
            }),
          ],
        ],
      ),
    ),
  );
}

class _PinnedArtistTile extends StatelessWidget {
  const _PinnedArtistTile({required this.group});

  final ArtistGroup group;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => openArtist(context, group),
      onLongPress: () => showArtistMenu(context, group),
      onSecondaryTap: () => showArtistMenu(context, group),
      child: SizedBox(
        width: 90,
        height: 90,
        // round picture, no play button on it
        child: ClipOval(
          child: CoverImage(path: group.cover, cacheWidth: 300),
        ),
      ),
    );
  }
}

class _RectClip extends CustomClipper<Rect> {
  const _RectClip(this.l, this.r);
  final double l;
  final double r;
  @override
  Rect getClip(Size s) => Rect.fromLTRB(l, 0, r, s.height);
  @override
  bool shouldReclip(_RectClip o) => o.l != l || o.r != r;
}

class _RowClip extends CustomClipper<Rect> {
  const _RowClip();
  @override
  Rect getClip(Size s) => Rect.fromLTRB(0, 0, s.width, s.height);
  @override
  bool shouldReclip(_RowClip o) => false;
}

/// Artist row: same swipe as a tape row (swipe right = pin + play).
class ArtistRow extends StatefulWidget {
  const ArtistRow({super.key, required this.group});

  final ArtistGroup group;

  @override
  State<ArtistRow> createState() => _ArtistRowState();
}

class _ArtistRowState extends State<ArtistRow> {
  static const double _openR = 120;
  static const Duration _snap = Duration(milliseconds: 130);

  double _target = 0;
  double _raw = 0;
  bool _pressed = false;
  bool _hDrag = false;
  double _vy = 0;

  void _close() {
    if (!mounted) return;
    setState(() {
      _target = 0;
      _raw = 0;
      _pressed = false;
    });
  }

  @override
  void didUpdateWidget(covariant ArtistRow old) {
    super.didUpdateWidget(old);
    if (old.group.key != widget.group.key) {
      _target = 0;
      _raw = 0;
    }
  }

  void _setPressed(bool v) {
    if (_pressed != v && mounted) setState(() => _pressed = v);
  }

  Widget _tile(Color color, BorderRadius radius, IconData icon, double size,
      VoidCallback onTap) {
    const iconColor = Colors.white;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(color: color, borderRadius: radius),
          child: Icon(icon, color: iconColor, size: size),
        ),
      ),
    );
  }

  void _onDragUpdate(DragUpdateDetails d) {
    _raw = (_raw + d.delta.dx).clamp(-600.0, 600.0).toDouble();
    final next = _raw > _openR / 2 ? _openR : 0.0;
    if (next != _target) setState(() => _target = next);
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final store = context.read<LibraryStore>();
    final player = context.read<PlayerController>();
    final n = g.albums.length;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: _target),
      duration: _snap,
      curve: Curves.easeInOut,
      builder: (context, off, _) {
        return ClipRect(
          child: Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: (_) {
                    _vy = 0;
                    _setPressed(true);
                  },
                  onPointerMove: (e) {
                    _vy += e.delta.dy;
                    if (!_hDrag && _vy.abs() > 10) _setPressed(false);
                  },
                  onPointerUp: (_) => _setPressed(false),
                  onPointerCancel: (_) => _setPressed(false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) {
                      _hDrag = true;
                      _raw = _target;
                    },
                    onHorizontalDragUpdate: _onDragUpdate,
                    onHorizontalDragEnd: (_) => _hDrag = false,
                    onHorizontalDragCancel: () => _hDrag = false,
                    onTap: () {
                      if (_target != 0) {
                        _close();
                        return;
                      }
                      openArtist(context, g);
                    },
                    onLongPress: () => showArtistMenu(context, g),
                    onSecondaryTap: () => showArtistMenu(context, g),
                    child: ClipRect(
                      clipper: const _RowClip(),
                      child: Transform.translate(
                        offset: Offset(off, 0),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 90),
                            decoration: BoxDecoration(
                              color: _pressed ? const Color(0xFF28282A) : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 60,
                                    height: 60,
                                    child: CoverImage(
                                        path: g.cover, cacheWidth: 200),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        g.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 16,
                                            height: 1.3,
                                            letterSpacing: 0.45,
                                            color: Colors.white),
                                      ),
                                      Text(
                                        '$n ${n == 1 ? 'Tape' : 'Tapes'}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 14,
                                            letterSpacing: 0.2,
                                            color: kRowMuted),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (off > 0.5)
                Positioned(
                  left: 12,
                  top: 6,
                  width: _openR,
                  height: 60,
                  child: ClipRect(
                    clipper: _RectClip(0, off.clamp(0.0, _openR).toDouble()),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _tile(
                          Accent.pinTile,
                          const BorderRadius.horizontal(left: Radius.circular(12)),
                          Icons.push_pin,
                          22,
                          () {
                            _close();
                            store.toggleArtistPin(g.key);
                          },
                        ),
                        _tile(
                          Accent.picked,
                          const BorderRadius.horizontal(right: Radius.circular(12)),
                          Icons.play_arrow,
                          22,
                          () {
                            _close();
                            final refs = store.tracksOfArtist(g);
                            if (refs.isNotEmpty) player.playQueue(refs, 0);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
