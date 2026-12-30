import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../models.dart';
import '../player_controller.dart';
import '../playlist_files.dart';
import '../song_export.dart';
import '../theme.dart';
import '../widgets/no_press_tint.dart';
import '../widgets/add_tracks_sheet.dart';
import '../widgets/bottom_deck.dart';
import '../widgets/cover_image.dart';
import '../widgets/dithered_fill.dart';
import '../widgets/export_magic.dart';
import '../widgets/fade_route.dart';
import '../widgets/menus.dart';
import '../widgets/playlist_cover.dart';
import '../widgets/swipe_track_row.dart';

/// Playlist page: back + "Add Tracks", cover, title, shuffle + play,
/// the tracks, "N Tracks / N Artists / M min" under them (drag the handle to reorder), bottom bar.
class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.playlist});

  final Playlist playlist;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  final Set<String> _asked = {};

  // ---- selection mode (long-press a song) ----
  bool _selMode = false;
  BuildContext? _coverContext;
  final Set<String> _sel = {};

  void _enterSel(String id) {
    HapticFeedback.mediumImpact();
    setState(() {
      _selMode = true;
      _sel.add(id);
    });
  }

  void _toggleSel(String id) {
    setState(() {
      if (!_sel.remove(id)) _sel.add(id);
      if (_sel.isEmpty) _selMode = false; // nothing left selected
    });
  }

  void _exitSel() {
    if (!_selMode && _sel.isEmpty) return;
    setState(() {
      _selMode = false;
      _sel.clear();
    });
  }

  // Selected songs in the order of the playlist.
  List<String> _selectedIds(List<TrackRef> tracks) =>
      [for (final r in tracks) if (_sel.contains(r.track.id)) r.track.id];

  Future<void> _deleteSelected(List<TrackRef> tracks) async {
    final store = context.read<LibraryStore>();
    final ids = _selectedIds(tracks);
    _exitSel();
    if (ids.isEmpty) return;
    await store.removeManyFromPlaylist(widget.playlist, ids);
    if (mounted) {
      snack(context, ids.length == 1 ? 'Removed 1 song' : 'Removed ${ids.length} songs');
    }
  }

  Future<void> _addSelectedTo(List<TrackRef> tracks) async {
    final ids = _selectedIds(tracks);
    if (ids.isEmpty) return;
    await showAddToPlaylist(context, ids);
    if (mounted) _exitSel();
  }

  Future<void> _exportSelected(List<TrackRef> tracks) async {
    final chosen = [for (final r in tracks) if (_sel.contains(r.track.id)) r];
    final saved = await exportSongs(context, chosen,
        name: widget.playlist.name,
        cover: playlistCoverProvider(context, widget.playlist),
        from: coverRect(_coverContext));
    if (saved && mounted) _exitSel();
  }

  // Reads the length of every track once so the "M min" total is right.
  void _askDurations(List<TrackRef> tracks) {
    final store = context.read<LibraryStore>();
    final todo = tracks
        .where((r) =>
            r.track.durationMs == null && !r.track.isVideo && _asked.add(r.track.id))
        .toList();
    if (todo.isEmpty) return;
    () async {
      for (final r in todo) {
        await store.ensureAudioDuration(r.track);
      }
      if (mounted) setState(() {});
    }();
  }

  void _dotsMenu() {
    final store = context.read<LibraryStore>();
    final playlist = widget.playlist;
    final nav = Navigator.of(context);
    if (playlist.isMostPlayed) {
      // Automatic playlist: nothing to edit, only play it.
      final pl = context.read<PlayerController>();
      final tracks = store.playlistTracks(playlist);
      showModalBottomSheet<void>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.play_arrow_rounded, color: kOrange),
                title: const Text('Play'),
                onTap: () {
                  Navigator.pop(sheet);
                  if (tracks.isNotEmpty) pl.playQueue(tracks, 0);
                },
              ),
              ListTile(
                leading: Icon(Icons.shuffle_rounded, color: kOrange),
                title: const Text('Shuffle'),
                onTap: () {
                  Navigator.pop(sheet);
                  if (tracks.isNotEmpty) pl.playQueue(tracks, 0, shuffleOn: true);
                },
              ),
              ListTile(
                leading: Icon(Icons.refresh_rounded, color: kOrange),
                title: const Text('Refresh'),
                onTap: () {
                  Navigator.pop(sheet);
                  store.reloadPlayCounts();
                },
              ),
            ],
          ),
        ),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.edit_outlined, color: kOrange),
              title: const Text('Edit playlist'),
              onTap: () {
                Navigator.pop(sheet);
                showPlaylistEditor(context, existing: playlist);
              },
            ),
            ListTile(
              leading: Icon(Icons.upload_rounded, color: kOrange),
              title: const Text('Export (M3U / M3U8)'),
              onTap: () {
                Navigator.pop(sheet);
                exportPlaylist(context, playlist);
              },
            ),
            if (!playlist.isFavorites)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                title: const Text('Delete playlist'),
                onTap: () async {
                  Navigator.pop(sheet);
                  await store.deletePlaylist(playlist);
                  nav.maybePop();
                },
              ),
          ],
        ),
      ),
    );
  }

  static const double _rowH = 72; // one song row (cover 44 + two text lines)

  Widget _tile(BuildContext context, LibraryStore store, PlayerController pl,
      Playlist playlist, List<TrackRef> tracks, int i, String? curId, Key? key) {
    final r = tracks[i];
    final active = curId == r.track.id;
    final selected = _sel.contains(r.track.id);
    return Material(
      key: key,
      type: MaterialType.transparency,
      child: SwipeTrackRow(
        enabled: !_selMode,
        canDelete: !playlist.isMostPlayed,
        onPlayNext: () {
          pl.playNextMany([r]);
          snack(context, 'Playing next');
        },
        onDelete: () => store.removeFromPlaylist(playlist, r.track.id),
        child: NoPressTint(
          child: ListTile(
            onTap: () {
              if (_selMode) {
                _toggleSel(r.track.id);
              } else {
                pl.playQueue(tracks, i);
              }
            },
            onLongPress: _selMode ? null : () => _enterSel(r.track.id),
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // round selection mark slides in on the left of the cover
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.centerLeft,
                  child: _selMode
                      ? Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: SelectCircle(selected: selected),
                        )
                      : const SizedBox(width: 0, height: 24),
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: CoverImage(path: r.album.coverPath, cacheWidth: 140),
                  ),
                ),
              ],
            ),
            title: Text(
              r.track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: kPoppins,
                fontSize: 16,
                color: active ? kChipOrange : Colors.white,
              ),
            ),
            subtitle: Text(
              playlist.isMostPlayed
                  ? '${store.playCount(r.track.id)} played  |  ${r.album.artist}'
                  : r.album.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: kPoppins,
                fontSize: 12.5,
                color: Color(0xFF9A9A9E),
              ),
            ),
            trailing: (playlist.isMostPlayed || _selMode)
                ? null
                : ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_handle, color: Colors.white38),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final pl = context.watch<PlayerController>();
    final playlist = widget.playlist;
    final tracks = store.playlistTracks(playlist);
    final curId = pl.current?.track.id;
    final empty = tracks.isEmpty;

    _askDurations(tracks);
    final totalMs = tracks.fold<int>(0, (sum, r) => sum + (r.track.durationMs ?? 0));
    final mins = (totalMs / 60000).round();
    final artistCount = tracks.map((r) => r.album.artist).toSet().length;
    final emptyHint = playlist.isMostPlayed && empty;
    final info = emptyHint
        ? 'Play some songs and they show up here'
        : '${tracks.length} ${tracks.length == 1 ? 'Track' : 'Tracks'} / '
            '$artistCount ${artistCount == 1 ? 'Artist' : 'Artists'} / $mins min';

    final dim = empty ? 0.38 : 1.0;

    return PopScope(
      canPop: !_selMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exitSel();
      },
      child: DetailShell(
      deck: _selMode
          ? SelectionBar(
              onAddTo: () => _addSelectedTo(tracks),
              onExport: () => _exportSelected(tracks),
              onDelete: playlist.isMostPlayed ? null : () => _deleteSelected(tracks),
            )
          : BottomDeck(onDots: _dotsMenu, showProgress: true),
      body: Stack(
        clipBehavior: Clip.none,
        children: [
          // Glow behind the cover (every playlist): the app color exactly as picked
          Positioned(
              left: 0,
              right: 0,
              top: -MediaQuery.of(context).padding.top,
              child: IgnorePointer(
                child: DitheredFill.glow(
                  color: Accent.picked,
                  height: 560,
                ),
              ),
            ),
          Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
                    child: Row(
                      children: [
                        IconButton(
                          icon: Icon(_selMode ? Icons.close : Icons.arrow_back),
                          onPressed: () => _selMode
                              ? _exitSel()
                              : Navigator.of(context).maybePop(),
                        ),
                        if (_selMode)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Text(
                              '${_sel.length} selected',
                              style: const TextStyle(
                                fontFamily: kPoppins,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        const Spacer(),
                        if (_selMode)
                          TextButton(
                            onPressed: () => setState(() {
                              if (_sel.length == tracks.length) {
                                _sel.clear();
                                _selMode = false;
                              } else {
                                _sel
                                  ..clear()
                                  ..addAll(tracks.map((r) => r.track.id));
                              }
                            }),
                            child: Text(
                              _sel.length == tracks.length ? 'Select none' : 'Select all',
                              style: const TextStyle(
                                fontFamily: kPoppins,
                                fontSize: 16.5,
                                color: Colors.white,
                              ),
                            ),
                          )
                        else if (!playlist.isMostPlayed)
                          TextButton(
                            onPressed: () => showAddTracksSheet(context, playlist),
                            child: const Text(
                              'Add Tracks',
                              style: TextStyle(
                                fontFamily: kPoppins,
                                fontSize: 16.5,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: CustomScrollView(
                      slivers: [
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Builder(builder: (c) {
                                      _coverContext = c;
                                      return PlaylistCover(
                                          playlist: playlist, cacheWidth: 1000);
                                    }),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            playlist.displayName,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontFamily: kPoppins,
                                              fontSize: 22,
                                              fontWeight: FontWeight.w900,
                                              color: Colors.white,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            playlist.isMostPlayed
                                                ? 'Top 100'
                                                : playlist.isFavorites
                                                    ? 'curated by you'
                                                    : 'created by you',
                                            style: const TextStyle(
                                              fontFamily: kPoppins,
                                              fontSize: 16,
                                              fontWeight: FontWeight.w300,
                                              color: Colors.white54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        Icons.shuffle_rounded,
                                        size: 30,
                                        color: kChipOrange.withAlpha((255 * dim).round()),
                                      ),
                                      onPressed: empty
                                          ? null
                                          : () => pl.playQueue(tracks, 0, shuffleOn: true),
                                    ),
                                    const SizedBox(width: 8),
                                    GestureDetector(
                                      onTap: empty ? null : () => pl.playQueue(tracks, 0),
                                      child: Container(
                                        width: 50,
                                        height: 50,
                                        decoration: BoxDecoration(
                                          color: kChipOrange.withAlpha((255 * (empty ? 0.4 : 1.0)).round()),
                                          borderRadius: BorderRadius.circular(18),
                                        ),
                                        child: const Icon(Icons.play_arrow_rounded,
                                            color: Colors.white, size: 34),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (emptyHint)
                                Padding(
                                  padding: const EdgeInsets.only(top: 26, bottom: 14),
                                  child: Center(
                                    child: Text(
                                      info,
                                      style: TextStyle(
                                        fontFamily: kPoppins,
                                        fontSize: 13,
                                        color: kChipOrange,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                const SizedBox(height: 18),
                            ],
                          ),
                        ),
                        if (playlist.isMostPlayed)
                          // Most played: sorted by plays, then A-Z. When a song
                          // gets another play it slides up to its new place.
                          SliverToBoxAdapter(
                            child: SizedBox(
                              height: tracks.length * _rowH,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  for (var i = 0; i < tracks.length; i++)
                                    AnimatedPositioned(
                                      key: ValueKey('mp_${tracks[i].track.id}'),
                                      duration: const Duration(milliseconds: 380),
                                      curve: Curves.easeInOutCubic,
                                      left: 0,
                                      right: 0,
                                      top: i * _rowH,
                                      height: _rowH,
                                      child: RepaintBoundary(
                                        child: _tile(context, store, pl, playlist,
                                            tracks, i, curId, null),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          )
                        else
                        SliverReorderableList(
                          itemCount: tracks.length,
                          onReorder: (o, n) {
                            if (n > o) n -= 1;
                            store.reorderPlaylist(playlist, o, n);
                          },
                          itemBuilder: (c, i) => _tile(context, store, pl, playlist,
                              tracks, i, curId, ValueKey('${tracks[i].track.id}_$i')),
                        ),
                        if (!emptyHint)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Center(
                                child: Text(
                                  info,
                                  style: TextStyle(
                                    fontFamily: kPoppins,
                                    fontSize: 13,
                                    color: kChipOrange,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        const SliverToBoxAdapter(child: SizedBox(height: 120)),
                      ],
                    ),
                  ),
                ],
              ),
        ],
      ),
    ),
    );
  }
}
