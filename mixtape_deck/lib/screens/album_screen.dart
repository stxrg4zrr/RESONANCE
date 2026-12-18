import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../art_color.dart';
import '../library_store.dart';
import '../models.dart';
import '../player_controller.dart';
import '../theme.dart';
import '../widgets/no_press_tint.dart';
import '../widgets/cover_image.dart';
import '../widgets/menus.dart';
import '../widgets/bottom_deck.dart';
import '../widgets/dithered_fill.dart';
import '../widgets/fade_route.dart';
import '../widgets/playing_wave.dart';
import '../widgets/swipe_track_row.dart';

/// Long-press the cover for more options (play next, queue, edit tags, delete).
/// Long-press a track for its menu.
class AlbumScreen extends StatelessWidget {
  const AlbumScreen({super.key, required this.album});

  final Album album;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final pl = context.watch<PlayerController>();
    final refs = store.tracksOf(album);
    final curId = pl.current?.track.id;
    final multiDisc = refs.map((r) => r.track.disc).toSet().length > 1;

    return DetailShell(
      deck: BottomDeck(
        onDots: () => showAlbumMenu(context, album,
            onDeleted: () => Navigator.of(context).maybePop()),
        showProgress: true,
      ),
      body: Stack(
        clipBehavior: Clip.none,
        children: [
          // Spotify-style glow: the cover's color fading into the background
          Positioned(
            left: 0,
            right: 0,
            top: -MediaQuery.of(context).padding.top,
            child: IgnorePointer(
              child: TapeColorBuilder(
                path: album.coverPath,
                builder: (context, c) =>
                    DitheredFill.glow(color: ArtColor.deep(c, l: 0.30), height: 560),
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
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const Spacer(),
                IconButton(
                  tooltip: album.pinned ? 'Unpin' : 'Pin to top',
                  icon: Icon(
                      album.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      color: kOrange),
                  onPressed: () => store.togglePin(album),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 120),
              children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GestureDetector(
              onLongPress: () => showAlbumMenu(context, album,
                  onDeleted: () => Navigator.of(context).maybePop()),
              child: AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: CoverImage(path: album.coverPath, cacheWidth: 1000),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(album.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 4),
                      Text(
                        album.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 16,
                            fontWeight: FontWeight.w300),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.shuffle_rounded, size: 30, color: kChipOrange),
                  onPressed: refs.isEmpty
                      ? null
                      : () => pl.playQueue(refs, 0, shuffleOn: true),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: refs.isEmpty ? null : () => pl.playQueue(refs, 0),
                  child: Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: kChipOrange,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(Icons.play_arrow_rounded,
                        color: Colors.white, size: 34),
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < refs.length; i++) ...[
            if (multiDisc && (i == 0 || refs[i].track.disc != refs[i - 1].track.disc))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
                child: Text('Disc ${refs[i].track.disc}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w900)),
              ),
            // swipe right = play next (same animation as in the playlists)
            Material(
              type: MaterialType.transparency,
              child: SwipeTrackRow(
              enabled: true,
              canDelete: false,
              onDelete: () {},
              onPlayNext: () {
                pl.playNextMany([refs[i]]);
                snack(context, 'Playing next');
              },
              child: NoPressTint(
              child: SizedBox(
              height: 59,
              // Same look as Tape Eater: number flush with the cover's left
              // edge, regular-weight Poppins, "..." button on the right.
              child: ListTile(
              onTap: () => pl.playQueue(refs, i),
              onLongPress: () => showTrackMenu(context, refs[i]),
              contentPadding: const EdgeInsets.only(left: 16, right: 6),
              horizontalTitleGap: 0,
              leading: SizedBox(
                width: 30,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: curId == refs[i].track.id
                      ? PlayingWave(playing: pl.playing, color: kOrange)
                      : Text('${refs[i].track.number}',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w300,
                              color: Colors.white54)),
                ),
              ),
              title: Text(
                refs[i].track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w300,
                  color: curId == refs[i].track.id ? kOrange : Colors.white,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (refs[i].track.isVideo)
                    const Icon(Icons.videocam_outlined, size: 18, color: Colors.white38),
                  Builder(
                    builder: (btn) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => showTrackDotsMenu(btn, context, refs[i]),
                      child: const SizedBox(
                        width: 44,
                        height: 44,
                        child: Icon(Icons.more_horiz_rounded,
                            size: 22, color: Colors.white70),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ),
            ),
              ),
            ),
          ],
              ],
            ),
          ),
        ],
      ),
        ],
      ),
    );
  }
}
