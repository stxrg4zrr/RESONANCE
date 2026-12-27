import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../models.dart';
import '../player_controller.dart';
import '../playlist_files.dart';
import '../theme.dart';
import '../widgets/menus.dart';
import '../widgets/fade_route.dart';
import '../widgets/playlist_cover.dart';
import 'playlist_screen.dart';

class PlaylistsTab extends StatelessWidget {
  const PlaylistsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final lists = store.playlists;

    return ListView(
      padding: const EdgeInsets.only(bottom: 100),
      children: [
        const SizedBox(
          height: 52,
          child: Padding(
            padding: EdgeInsets.fromLTRB(13, 2, 12, 0),
            child: SizedBox(
              height: 48,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('All',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ),
        for (final pl in lists) _PlaylistRow(playlist: pl),
        const SizedBox(height: 14),
        Center(
          child: TextButton(
            onPressed: () => showPlaylistEditor(context),
            child: Text('+ Create Playlist',
                style: TextStyle(color: kChipOrange, fontSize: 16)),
          ),
        ),
        Center(
          child: TextButton(
            onPressed: () => importPlaylists(context),
            child: Text('Import M3U / M3U8',
                style: TextStyle(color: kChipOrange, fontSize: 16)),
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: Text(
            '${store.playlists.where((x) => !x.isFavorites && !x.isMostPlayed).length} Playlists  |  '
            '${store.playlistArtistTotal} Artists  |  '
            '${store.playlistTrackTotal} Tracks',
            style: TextStyle(color: kChipOrange, fontSize: 15),
          ),
        ),
      ],
    );
  }
}

class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    final color = Color(playlist.colorValue);
    return SizedBox(
      height: 72,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
            fadeRoute<void>((_) => PlaylistScreen(playlist: playlist))),
        onLongPress: () => _menu(context, store),
        onSecondaryTap: () => _menu(context, store),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: PlaylistCover(playlist: playlist, cacheWidth: 200),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  playlist.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 19,
                      // Favorites is always white; other playlists keep their color
                      color: (playlist.isFavorites || playlist.isMostPlayed)
                          ? Colors.white
                          : color),
                ),
              ),
              // Flame sits to the RIGHT of "Most played".
              if (playlist.isMostPlayed) ...[
                const SizedBox(width: 6),
                const FlameIcon(size: 26),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _menu(BuildContext context, LibraryStore store) {
    final player = context.read<PlayerController>();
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
                final t = store.playlistTracks(playlist);
                if (t.isNotEmpty) player.playQueue(t, 0);
              },
            ),
            if (!playlist.isMostPlayed)
              ListTile(
                leading: Icon(Icons.edit_outlined, color: kOrange),
                title: const Text('Edit (name, color, cover)'),
                onTap: () {
                  Navigator.pop(sheet);
                  showPlaylistEditor(context, existing: playlist);
                },
              ),
            if (!playlist.isMostPlayed)
              ListTile(
                leading: Icon(Icons.upload_rounded, color: kOrange),
                title: const Text('Export (M3U / M3U8)'),
                onTap: () {
                  Navigator.pop(sheet);
                  exportPlaylist(context, playlist);
                },
              ),
            if (!playlist.isFavorites && !playlist.isMostPlayed)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                title: const Text('Delete playlist'),
                onTap: () {
                  Navigator.pop(sheet);
                  store.deletePlaylist(playlist);
                },
              ),
          ],
        ),
      ),
    );
  }
}


/// Plain outlined flame (white, rounded stroke), drawn to match the
/// "Most played" reference picture.
class FlameIcon extends StatelessWidget {
  const FlameIcon({super.key, this.size = 26});
  final double size;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: size, height: size, child: CustomPaint(painter: _FlamePainter()));
}

class _FlamePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24; // 24 x 24 grid
    final p = Path()
      ..moveTo(9.3 * k, 3.2 * k)
      ..cubicTo(8.6 * k, 6.2 * k, 4.9 * k, 9.4 * k, 4.9 * k, 14 * k)
      ..cubicTo(4.9 * k, 18 * k, 8 * k, 20.8 * k, 11.9 * k, 20.8 * k)
      ..cubicTo(15.9 * k, 20.8 * k, 19.1 * k, 18 * k, 19.1 * k, 14 * k)
      ..cubicTo(19.1 * k, 11.4 * k, 18.2 * k, 9.3 * k, 16.9 * k, 7.6 * k)
      ..lineTo(14.2 * k, 10.7 * k)
      ..cubicTo(12.9 * k, 8.3 * k, 11.1 * k, 5.6 * k, 9.3 * k, 3.2 * k)
      ..close();
    canvas.drawPath(
      p,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1 * k
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
