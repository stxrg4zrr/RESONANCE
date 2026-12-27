import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../models.dart';
import '../player_controller.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/alphabet_bar.dart';
import '../widgets/cover_image.dart';
import '../widgets/menus.dart';
import '../widgets/sort_menu.dart';
import '../desktop_split.dart';

const double _rowH = 72;
const double _pinnedBlock = 120; // 30 gap + 90 tiles
const double _headerWithPinned = 90;
const double _headerNoPinned = 76;

class TapesTab extends StatefulWidget {
  const TapesTab({super.key});

  @override
  State<TapesTab> createState() => _TapesTabState();
}

class _TapesTabState extends State<TapesTab> {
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

  // The A-Z bar only shows while the list is moving (or while you hold it).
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

  void _jump(String letter, List<Album> albums, bool hasPinned, LibraryStore store) {
    _dragging = true;
    _showBar();
    if (_bubble != letter) setState(() => _bubble = letter);
    if (albums.isEmpty || !_sc.hasClients) return;
    final target = letter == '#' ? 0 : letter.codeUnitAt(0) - 64;
    var best = 0;
    var bestD = 1 << 30;
    for (var i = 0; i < albums.length; i++) {
      final l = letterOf(store.keyOf(albums[i]));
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
    final double off = base + best * _rowH;
    _sc.jumpTo(math.min(off, _sc.position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final albums = store.albums;
    final pinned = store.pinned;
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
                          itemBuilder: (_, i) => PinnedTile(album: pinned[i]),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: hasPinned ? _headerWithPinned : _headerNoPinned,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(11, hasPinned ? 20.5 : 10,
                          MediaQuery.of(context).orientation == Orientation.landscape ? 48 : 12, 0),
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
                if (albums.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(
                        child: Text('No tapes match.', style: TextStyle(color: kMuted)),
                      ),
                    ),
                  )
                else
                  SliverFixedExtentList(
                    itemExtent: _rowH,
                    delegate: SliverChildBuilderDelegate(
                      // Keyed by album: a row's swipe state belongs to its
                      // tape, never to the screen position it happens to be in.
                      (c, i) => AlbumRow(
                          key: ValueKey<String>(albums[i].id), album: albums[i]),
                      childCount: albums.length,
                      findChildIndexCallback: (key) {
                        if (key is! ValueKey<String>) return null;
                        final idx = albums.indexWhere((a) => a.id == key.value);
                        return idx < 0 ? null : idx;
                      },
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: Center(
                      child: Text(
                        '${store.count} Tapes | ${store.visibleTrackCount} Tracks',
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
        if (albums.length > 1)
          Positioned(
            right: 8,
            top: 0,
            bottom: MediaQuery.of(context).orientation == Orientation.landscape ? 76 : 110,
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
                onLetter: (l) => _jump(l, albums, hasPinned, store),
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

  void _showSort(BuildContext anchor, LibraryStore store) {
    const modes = [SortMode.titleAsc, SortMode.artistAsc, SortMode.newest];
    final sel = store.sort == SortMode.artistAsc
        ? 1
        : (store.sort == SortMode.newest ? 2 : 0);
    showSortMenu(
      anchor,
      labels: const ['Album', 'Artist', 'Recently Added'],
      selected: sel,
      descending: store.sortDesc,
      onPick: (i) => store.setSort(modes[i]),
      onDirection: store.setSortDesc,
    );
  }
}

class PinnedTile extends StatelessWidget {
  const PinnedTile({required this.album});

  final Album album;

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerController>();
    return GestureDetector(
      onTap: () => openTape(context, album),
      onLongPress: () => showAlbumMenu(context, album),
      onSecondaryTap: () => showAlbumMenu(context, album),
      child: SizedBox(
        width: 90,
        height: 90,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CoverImage(path: album.coverPath, cacheWidth: 300),
              Positioned(
                left: 6,
                bottom: 6,
                child: GestureDetector(
                  onTap: () => player.playAlbum(album, 0),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: const Color(0xB3000000),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(Icons.play_arrow_rounded, size: 20),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AlbumRow extends StatefulWidget {
  const AlbumRow({super.key, required this.album});

  final Album album;

  @override
  State<AlbumRow> createState() => AlbumRowState();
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

/// Row content runs all the way to the right edge of the screen.
class _RowClip extends CustomClipper<Rect> {
  const _RowClip();
  @override
  Rect getClip(Size s) => Rect.fromLTRB(0, 0, s.width, s.height);
  @override
  bool shouldReclip(_RowClip o) => false;
}

/// Swipe behaviour copied from Tape Eater (measured frame by frame from a
/// screen recording):
///  * the row does NOT follow the finger; it has three resting places
///    (delete shown / closed / pin+play shown) and jumps to the nearest one
///    of "where it started + how far you dragged";
///  * so you must drag past half of a button's width (a firm swipe) before
///    anything happens; a short or lazy swipe does nothing;
///  * the jump takes about 130 ms; the buttons stay in place and are
///    revealed by the row moving away;
///  * while a finger is on the row it shows a gray rounded highlight.
class AlbumRowState extends State<AlbumRow> {
  static const double _openR = 120; // swipe right: pin + play tiles (2 x 60)
  static const double _openL = 72; // swipe left: delete tile (72 wide)
  static const Duration _snap = Duration(milliseconds: 130);

  /// The one row that is currently swiped open. When another row opens, this
  /// one snaps shut, so two tapes are never swiped at the same time.
  static AlbumRowState? _openRow;

  double _target = 0; // resting place: -72, 0 or 120
  double _raw = 0; // where the finger would have put the row
  bool _pressed = false;
  bool _hDrag = false;
  double _vy = 0;

  @override
  void dispose() {
    if (identical(_openRow, this)) _openRow = null;
    super.dispose();
  }

  void _close() {
    if (identical(_openRow, this)) _openRow = null;
    if (!mounted) return;
    setState(() {
      _target = 0;
      _raw = 0;
      _pressed = false;
    });
  }

  @override
  void didUpdateWidget(covariant AlbumRow old) {
    super.didUpdateWidget(old);
    if (old.album.id != widget.album.id) {
      _target = 0;
      _raw = 0;
    }
  }

  void _setPressed(bool v) {
    if (_pressed != v && mounted) setState(() => _pressed = v);
  }

  Future<void> _delete() async {
    final album = widget.album;
    final store = context.read<LibraryStore>();
    final player = context.read<PlayerController>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete this tape?'),
        content: Text('"${album.title}" and its files will be removed from this phone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Delete', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    _close(); // the swipe always snaps back, whatever the answer was
    if (ok == true) {
      if (player.current?.album.id == album.id) await player.stop();
      await store.deleteAlbum(album);
    }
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
    final next = _raw < -_openL / 2 ? -_openL : (_raw > _openR / 2 ? _openR : 0.0);
    if (next != _target) {
      if (next != 0 && !identical(_openRow, this)) {
        final other = _openRow;
        _openRow = this;
        other?._close();
      } else if (next == 0 && identical(_openRow, this)) {
        _openRow = null;
      }
      setState(() => _target = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    final store = context.read<LibraryStore>();
    final player = context.read<PlayerController>();

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: _target),
      duration: _snap,
      curve: Curves.easeInOut,
      builder: (context, off, _) {
        return ClipRect(
          child: Stack(
            children: [
              // The row (transparent), cut 48 dp before the right edge.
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
                      openTape(context, album);
                    },
                    onLongPress: () => showAlbumMenu(context, album),
                    onSecondaryTap: () => showAlbumMenu(context, album),
                    child: ClipRect(
                      clipper: const _RowClip(),
                      child: Transform.translate(
                        offset: Offset(off, 0),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 90),
                            decoration: BoxDecoration(
                              color: _pressed
                                  ? const Color(0xFF28282A)
                                  : Colors.transparent,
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
                                        path: album.coverPath, cacheWidth: 200),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        album.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 16,
                                            height: 1.3,
                                            letterSpacing: 0.45,
                                            color: Colors.white),
                                      ),
                                      Text(
                                        album.artist,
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
              // Pin + play: fixed in place, revealed as the row moves right.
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
                            store.togglePin(album);
                          },
                        ),
                        _tile(
                          Accent.picked,
                          const BorderRadius.horizontal(right: Radius.circular(12)),
                          Icons.play_arrow,
                          22,
                          () {
                            _close();
                            player.playAlbum(album, 0);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              // Delete: fixed in place, revealed as the row moves left.
              if (off < -0.5)
                Positioned(
                  right: 12,
                  top: 6,
                  width: _openL,
                  height: 60,
                  child: ClipRect(
                    clipper: _RectClip(
                        (_openL + off).clamp(0.0, _openL).toDouble(), _openL),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _tile(
                          const Color(0xFFC63B42),
                          BorderRadius.circular(12),
                          Icons.delete,
                          28,
                          _delete,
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
