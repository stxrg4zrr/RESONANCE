import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../playback_settings.dart';
import '../player_controller.dart';
import '../theme.dart';
import 'audiomod_screen.dart';
import 'lyrics_screen.dart';
import '../widgets/no_press_tint.dart';
import '../widgets/cover_image.dart';
import '../widgets/fade_route.dart';
import '../widgets/menus.dart';
import '../widgets/nightcore_button.dart';
import '../widgets/play_pause_button.dart';
import '../widgets/seek_bar.dart';
import 'album_screen.dart';
import 'artist_screen.dart';
import 'vinyls_screen.dart';

Future<void> openNowPlaying(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(fadePageRoute<void>((_) => Platform.isWindows
          // Keep the phone-shaped player a comfortable width on a wide window.
          ? const ColoredBox(
              color: Colors.black,
              child: Center(child: SizedBox(width: 520, child: NowPlayingScreen())))
          : const NowPlayingScreen()));
}

void showQueueSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _QueueSheet(),
  );
}

class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    final store = context.watch<LibraryStore>();
    final r = pl.current;

    if (r == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
            child: Text('Nothing playing', style: TextStyle(color: kMuted))),
      );
    }

    final fav = store.isFavorite(r.track.id);
    final wide = MediaQuery.of(context).orientation == Orientation.landscape;

    final Widget art = GestureDetector(
                            onTap: () {
                              // Tap the cover = open its album (music keeps playing).
                              final nav = Navigator.of(context);
                              final album = r.album;
                              nav.pop();
                              nav.push(fadeRoute<void>(
                                  (_) => AlbumScreen(album: album)));
                            },
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: [
                                  // a touch stronger than the original glow
                                  BoxShadow(
                                    color: kOrange.withAlpha(0x58),
                                    blurRadius: 75,
                                    spreadRadius: 6,
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: CoverImage(
                                    path: r.album.coverPath, cacheWidth: 1000),
                              ),
                            ),
                          );
    final Widget info = Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Column(
                            children: [
                              Text(
                                r.track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    fontSize: 28, fontWeight: FontWeight.w800),
                              ),
                              // Tap the artist = open that artist in the Artists
                              // tab (same fade as the tapes; music keeps playing).
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: r.album.hidden
                                    ? null
                                    : () {
                                        final nav = Navigator.of(context);
                                        final key = LibraryStore.artistKeyOf(r.album);
                                        nav.pop();
                                        nav.push(fadeRoute<void>(
                                            (_) => ArtistScreen(artistKey: key)));
                                      },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Text(
                                    _wrapArtists(r.album.artist),
                                    textAlign: TextAlign.center,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 17, height: 1.35, color: kMuted),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
    final Widget seek = Padding(
                          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                          child: StreamBuilder<Duration?>(
                            stream: pl.durationStream,
                            initialData: pl.duration,
                            builder: (_, ds) => StreamBuilder<Duration>(
                              stream: pl.positionStream,
                              builder: (_, ps) => ValueListenableBuilder<Duration?>(
                                valueListenable: pl.scrub,
                                builder: (_, sc, __) => SeekBar(
                                  position:
                                      sc ?? ps.data ?? Duration.zero,
                                  duration: ds.data ?? Duration.zero,
                                  onSeek: pl.seek,
                                ),
                              ),
                            ),
                          ),
                        );
    final Widget controls = Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                iconSize: 28,
                                onPressed: pl.toggleShuffle,
                                icon: Icon(Icons.shuffle_rounded,
                                    color: pl.shuffle ? kOrange : Colors.white70),
                              ),
                              _HoldSeek(
                                forward: false,
                                pl: pl,
                                child: IconButton(
                                  iconSize: 42,
                                  onPressed: pl.previous,
                                  icon: const Icon(Icons.skip_previous_rounded),
                                ),
                              ),
                              PlayPauseButton(
                                playing: pl.playing,
                                onTap: pl.toggle,
                                size: 64,
                                diameter: 88,
                              ),
                              _HoldSeek(
                                forward: true,
                                pl: pl,
                                child: IconButton(
                                  iconSize: 42,
                                  onPressed: pl.next,
                                  icon: const Icon(Icons.skip_next_rounded),
                                ),
                              ),
                              IconButton(
                                iconSize: 28,
                                onPressed: () => store.toggleFavorite(r.track.id),
                                icon: Icon(
                                  fav ? Icons.favorite : Icons.favorite_border,
                                  color: fav ? kOrange : Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        );
    final Widget bottom = Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      iconSize: 26,
                      onPressed: pl.cycleLoop,
                      icon: Icon(
                        pl.loop == LoopMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        color: pl.loop == LoopMode.off ? Colors.white70 : kOrange,
                      ),
                    ),
                    const Expanded(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: LyricsBubble(),
                      ),
                    ),
                    IconButton(
                      iconSize: 26,
                      onPressed: () => showAddToPlaylist(context, [r.track.id]),
                      icon: const Icon(Icons.playlist_add_rounded,
                          color: Colors.white70),
                    ),
                  ],
                ),
              );

    return Scaffold(
      backgroundColor: kBlack,
      body: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 500) Navigator.of(context).pop();
        },
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    // Nightcore switch (swipe down still closes this screen).
                    // Not on iPhone: no Audiomod there.
                    if (Platform.isIOS) const SizedBox(width: 48) else Padding(
                      padding: const EdgeInsets.only(left: 2),
                      child: Builder(builder: (context) {
                        final ps = context.watch<PlaybackSettings>();
                        return NightcoreButton(
                            on: ps.nightcore,
                            onTap: () => ps.setNightcore(!ps.nightcore),
                            onLongPress: () => openAudiomod(context));
                      }),
                    ),
                    // Tap the title to open Vinyls.
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.of(context).push(
                            fadePageRoute<void>((_) => const VinylsScreen(fromPlayer: true))),
                        child: const SizedBox(
                          height: 48,
                          child: Center(
                            child: Text('Now Playing',
                                style: TextStyle(fontSize: 17, color: Colors.white70)),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.queue_music_rounded, size: 28),
                      onPressed: () => showQueueSheet(context),
                    ),
                  ],
                ),
              ),
              // Cover, title, seek bar and controls sit together (no big gap);
              // any spare height is split above and below the group.
              if (wide)
                Expanded(
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(32, 8, 16, 16),
                        child: AspectRatio(aspectRatio: 1, child: art),
                      ),
                      Expanded(
                        // Scrolls instead of overlapping on very short screens.
                        child: Center(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [info, seek, controls, bottom],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    const fixed = 22 + 60 + 66 + 92 + 16 + 28; // 2 artist lines
                    final cover = math.max(
                        160.0, math.min(c.maxWidth - 56, c.maxHeight - fixed));
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(width: cover, height: cover, child: art),
                        const SizedBox(height: 22),
                        info,
                        seek,
                        controls,
                      ],
                    );
                  },
                ),
              ),
              if (!wide) bottom,
            ],
          ),
        ),
      ),
    );
  }
}

/// Lets a long artist line wrap only between names, never inside one: the
/// spaces within each name are made non-breaking.
String _wrapArtists(String artists) => artists.splitMapJoin(
      RegExp(r',\s*|\s+&\s+'),
      onMatch: (m) => m[0]!.contains('&') ? '\u00A0& ' : ', ',
      onNonMatch: (name) => name.replaceAll(' ', '\u00A0'),
    );

/// Long press = fast-forward / rewind while held (tap still skips track).
class _HoldSeek extends StatelessWidget {
  const _HoldSeek(
      {required this.forward, required this.pl, required this.child});

  final bool forward;
  final PlayerController pl;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPressStart: (_) => pl.startScrub(forward),
      onLongPressEnd: (_) => pl.endScrub(),
      onLongPressCancel: pl.endScrub,
      child: child,
    );
  }
}

/// The whole queue. It opens with the playing song (orange) on top; scroll up
/// to see the songs already played. Shuffle re-shuffles the songs below it on
/// every press, the arrow button restores the old order.
class _QueueSheet extends StatefulWidget {
  const _QueueSheet();

  @override
  State<_QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends State<_QueueSheet> {
  static const double _rowH = 72;
  ScrollController? _sc;
  int _base = 0;

  /// Keeps the playing song on top when it changes, unless the user has
  /// scrolled somewhere else.
  void _follow(int base) {
    final sc = _sc;
    if (sc == null) {
      _sc = ScrollController(initialScrollOffset: base * _rowH);
    } else if (base != _base &&
        sc.hasClients &&
        (sc.offset - _base * _rowH).abs() < _rowH / 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !sc.hasClients) return;
        sc.animateTo(base * _rowH,
            duration: const Duration(milliseconds: 250), curve: Curves.easeInOut);
      });
    }
    _base = base;
  }

  @override
  void dispose() {
    _sc?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    final h = MediaQuery.of(context).size.height * 0.72;
    final items = pl.queue;
    final base = pl.index < 0 ? 0 : pl.index; // the playing song
    final left = math.max(0, items.length - base); // it and what follows
    final canShuffle = left > 1;
    _follow(base);

    return Container(
      height: h,
      decoration: const BoxDecoration(
        color: Color(0xFF151515),
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 20, 8, 6),
            // Stack keeps the title in the true middle, whatever the buttons.
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text('Queue  ·  $left',
                    style: const TextStyle(
                        fontFamily: kPoppins,
                        fontSize: 24,
                        fontWeight: FontWeight.w700)),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Save this queue as a playlist',
                      icon: const Icon(Icons.playlist_add_rounded, size: 28),
                      color: Colors.white70,
                      onPressed: items.isEmpty
                          ? null
                          : () => showPlaylistEditor(context,
                              thenAdd: [for (final r in items) r.track.id]),
                    ),
                    const Spacer(),
                    if (pl.canRestoreQueue)
                      IconButton(
                        tooltip: 'Original queue',
                        icon: const Icon(Icons.restart_alt_rounded, size: 28),
                        color: Colors.white70,
                        onPressed: pl.restoreOriginalQueue,
                      ),
                    IconButton(
                      tooltip: 'Shuffle',
                      icon: const Icon(Icons.shuffle_rounded, size: 28),
                      color: canShuffle
                          ? (pl.shuffle ? kOrange : Colors.white70)
                          : Colors.white24,
                      onPressed: canShuffle ? pl.shuffleQueue : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => ReorderableListView.builder(
              scrollController: _sc,
              buildDefaultDragHandles: false,
              // Enough room to put the playing song on top even near the end.
              padding: EdgeInsets.only(
                  bottom: math.max(24.0, box.maxHeight - left * _rowH)),
              itemExtent: _rowH,
              itemCount: items.length,
              onReorder: (o, n) {
                if (n > o) n -= 1;
                if (o <= base) return; // only upcoming songs move
                if (n <= base) n = base + 1;
                pl.move(o, n);
              },
              itemBuilder: (c, i) {
                final it = items[i];
                final cur = i == base;
                return NoPressTint(
                  key: ValueKey('q${i}_${it.track.id}'),
                  child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: CoverImage(path: it.album.coverPath, cacheWidth: 120),
                    ),
                  ),
                  title: Text(it.track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontFamily: kPoppins,
                          fontWeight: FontWeight.w600,
                          color: cur ? kOrange : Colors.white)),
                  subtitle: Text(it.album.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: kPoppins, color: kMuted)),
                  onTap: cur ? null : () => pl.jumpTo(i),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close, size: 22, color: kMuted),
                        onPressed: () => pl.removeAt(i),
                      ),
                      i <= base
                          ? const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.drag_handle, color: Colors.white12),
                            )
                          : ReorderableDragStartListener(
                              index: i,
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.drag_handle, color: kMuted),
                              ),
                            ),
                    ],
                  ),
                  ),
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }
}
