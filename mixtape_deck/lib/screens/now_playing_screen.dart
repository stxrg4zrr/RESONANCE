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

Future<void> openNowPlaying(BuildContext context) {
  return Navigator.of(context).push(fadePageRoute<void>((_) => const NowPlayingScreen()));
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
                    Padding(
                      padding: const EdgeInsets.only(left: 2),
                      child: Builder(builder: (context) {
                        final ps = context.watch<PlaybackSettings>();
                        return NightcoreButton(
                            on: ps.nightcore,
                            onTap: () => ps.setNightcore(!ps.nightcore),
                            onLongPress: () => openAudiomod(context));
                      }),
                    ),
                    const Expanded(
                      child: Center(
                        child: Text('Now Playing',
                            style: TextStyle(fontSize: 17, color: Colors.white70)),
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
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    const fixed = 22 + 60 + 66 + 92 + 16;
                    final cover = math.max(
                        160.0, math.min(c.maxWidth - 56, c.maxHeight - fixed));
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: cover,
                          height: cover,
                          child: GestureDetector(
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
                                borderRadius: BorderRadius.circular(26),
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
                                borderRadius: BorderRadius.circular(26),
                                child: CoverImage(
                                    path: r.album.coverPath, cacheWidth: 1000),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        Padding(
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
                                    r.album.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 18, color: kMuted),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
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
                        ),
                        Padding(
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
                        ),
                      ],
                    );
                  },
                ),
              ),
              Padding(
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
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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

/// Queue like Tape Eater: the song that plays is the FIRST row (orange) and
/// the songs that come after it are listed below. Shuffle re-shuffles the
/// songs below it on every press, the arrow button restores the old order.
class _QueueSheet extends StatelessWidget {
  const _QueueSheet();

  @override
  Widget build(BuildContext context) {
    final pl = context.watch<PlayerController>();
    final h = MediaQuery.of(context).size.height * 0.72;
    final base = pl.index < 0 ? 0 : pl.index; // rows start at the playing song
    final items = pl.queue.sublist(base.clamp(0, pl.queue.length));
    final canShuffle = items.length > 1;

    return Container(
      height: h,
      decoration: const BoxDecoration(
        color: Color(0xFF151515),
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text('Queue  ·  ${items.length}',
                      style: const TextStyle(
                          fontFamily: kPoppins,
                          fontSize: 24,
                          fontWeight: FontWeight.w700)),
                ),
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
          ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: items.length,
              onReorder: (o, n) {
                if (n > o) n -= 1;
                if (o == 0) return; // the playing song stays on top
                if (n < 1) n = 1;
                pl.move(o + base, n + base);
              },
              itemBuilder: (c, i) {
                final it = items[i];
                final cur = i == 0;
                return NoPressTint(
                  key: ValueKey('q${i + base}_${it.track.id}'),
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
                  onTap: cur ? null : () => pl.jumpTo(i + base),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close, size: 22, color: kMuted),
                        onPressed: () => pl.removeAt(i + base),
                      ),
                      cur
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
        ],
      ),
    );
  }
}
