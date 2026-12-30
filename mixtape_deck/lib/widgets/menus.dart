import 'package:flutter/material.dart';
import 'cover_picker.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../models.dart';
import '../playlist_files.dart';
import '../player_controller.dart';
import '../screens/edit_album_screen.dart';
import '../screens/video_screen.dart';
import '../theme.dart';
import 'create_playlist_sheet.dart';
import 'playlist_cover.dart';

void snack(BuildContext context, String msg) {
  final m = ScaffoldMessenger.of(context);
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
}

Widget _tile(IconData icon, String label, VoidCallback onTap, {Color? color}) {
  return ListTile(
    leading: Icon(icon, color: color ?? kOrange),
    title: Text(label),
    onTap: onTap,
  );
}

/// Long-press menu for an album.
Future<void> showAlbumMenu(BuildContext context, Album album,
    {VoidCallback? onDeleted}) async {
  final store = context.read<LibraryStore>();
  final player = context.read<PlayerController>();
  final refs = store.tracksOf(album);

  await showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _tile(Icons.play_arrow_rounded, 'Play', () {
              Navigator.pop(sheet);
              player.playQueue(refs, 0);
            }),
            _tile(Icons.shuffle_rounded, 'Shuffle', () {
              Navigator.pop(sheet);
              player.playQueue(refs, 0, shuffleOn: true);
            }),
            _tile(Icons.skip_next_rounded, 'Play next', () {
              Navigator.pop(sheet);
              player.playNextMany(refs);
              snack(context, 'Playing next');
            }),
            _tile(Icons.queue_music_rounded, 'Add to queue', () {
              Navigator.pop(sheet);
              player.addManyToQueue(refs);
              snack(context, 'Added to queue');
            }),
            _tile(Icons.playlist_add_rounded, 'Add to playlist', () {
              Navigator.pop(sheet);
              showAddToPlaylist(context, album.tracks.map((t) => t.id).toList());
            }),
            _tile(album.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                album.pinned ? 'Unpin from top' : 'Pin to top', () {
              Navigator.pop(sheet);
              store.togglePin(album);
            }),
            _tile(Icons.edit_outlined, 'Edit tags & cover', () {
              Navigator.pop(sheet);
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => EditAlbumScreen(album: album)));
            }),
            _tile(Icons.folder_zip_outlined, 'Export tape', () {
              Navigator.pop(sheet);
              exportSongs(context, refs, '${album.title} - ${album.artist}',
                  coverPath: album.coverPath);
            }),
            _tile(Icons.delete_outline, 'Delete tape', () async {
              Navigator.pop(sheet);
              final ok = await showDialog<bool>(
                context: context,
                builder: (d) => AlertDialog(
                  title: const Text('Delete this tape?'),
                  content: Text(
                      '"${album.title}" and its files will be removed from this phone.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(d, false),
                        child: const Text('Cancel')),
                    TextButton(
                        onPressed: () => Navigator.pop(d, true),
                        child: const Text('Delete',
                            style: TextStyle(color: Colors.redAccent))),
                  ],
                ),
              );
              if (ok == true) {
                await player.stop();
                await store.deleteAlbum(album);
                onDeleted?.call();
              }
            }, color: Colors.redAccent),
          ],
        ),
      ),
    ),
  );
}

/// Menu for one track: play next, add to queue, playlists, favorite.
Future<void> showTrackMenu(BuildContext context, TrackRef r,
    {Playlist? fromPlaylist}) async {
  final store = context.read<LibraryStore>();
  final player = context.read<PlayerController>();
  final fav = store.isFavorite(r.track.id);

  await showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(r.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
            _tile(Icons.skip_next_rounded, 'Play next', () {
              Navigator.pop(sheet);
              player.playNextMany([r]);
              snack(context, 'Playing next');
            }),
            _tile(Icons.queue_music_rounded, 'Add to queue', () {
              Navigator.pop(sheet);
              player.addManyToQueue([r]);
              snack(context, 'Added to queue');
            }),
            _tile(Icons.playlist_add_rounded, 'Add to playlist', () {
              Navigator.pop(sheet);
              showAddToPlaylist(context, [r.track.id]);
            }),
            _tile(fav ? Icons.favorite : Icons.favorite_border,
                fav ? 'Remove from Favorites' : 'Add to Favorites', () {
              Navigator.pop(sheet);
              store.toggleFavorite(r.track.id);
            }),
            if (r.track.isVideo)
              _tile(Icons.videocam_outlined, 'Watch video', () {
                Navigator.pop(sheet);
                Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => VideoScreen(item: r)));
              }),
            if (fromPlaylist != null)
              _tile(Icons.remove_circle_outline, 'Remove from this playlist', () {
                Navigator.pop(sheet);
                store.removeFromPlaylist(fromPlaylist, r.track.id);
              }, color: Colors.redAccent),
          ],
        ),
      ),
    ),
  );
}

/// The small popup of the "..." button on a tape's song row:
/// Favorite, Add Up Next, Add to Playlist (like Tape Eater).
///
/// [button] is the context of the "..." button (the menu opens at it),
/// [screen] is the context of the screen (for the snack bar / dialogs).
Future<void> showTrackDotsMenu(
    BuildContext button, BuildContext screen, TrackRef r) async {
  final store = screen.read<LibraryStore>();
  final player = screen.read<PlayerController>();
  final fav = store.isFavorite(r.track.id);

  final box = button.findRenderObject() as RenderBox;
  final overlay = Navigator.of(button).overlay!.context.findRenderObject() as RenderBox;
  final rect = Rect.fromPoints(
    box.localToGlobal(Offset.zero, ancestor: overlay),
    box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
  );

  const text = TextStyle(
      fontFamily: kPoppins, fontSize: 16, fontWeight: FontWeight.w300, color: Colors.white);

  final pick = await showMenu<String>(
    context: button,
    position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
    color: const Color(0xFF1C1C24),
    surfaceTintColor: Colors.transparent,
    elevation: 8,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    constraints: const BoxConstraints(minWidth: 150),
    items: [
      PopupMenuItem<String>(
        value: 'fav',
        height: 52,
        child: Row(
          children: [
            Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 24, color: fav ? kOrange : Colors.white70),
            const SizedBox(width: 12),
            const Text('Favorite', style: text),
          ],
        ),
      ),
      const PopupMenuItem<String>(
          value: 'next', height: 52, child: Text('Add Up Next', style: text)),
      const PopupMenuItem<String>(
          value: 'playlist', height: 52, child: Text('Add to Playlist', style: text)),
    ],
  );

  if (pick == null || !screen.mounted) return;
  switch (pick) {
    case 'fav':
      await store.toggleFavorite(r.track.id);
      break;
    case 'next':
      await player.playNextMany([r]);
      if (screen.mounted) snack(screen, 'Playing next');
      break;
    case 'playlist':
      await showAddToPlaylist(screen, [r.track.id]);
      break;
  }
}

/// Pick a playlist to add tracks to (or make a new one).
Future<void> showAddToPlaylist(BuildContext context, List<String> trackIds) async {
  final store = context.read<LibraryStore>();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text('Add to playlist',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            _tile(Icons.add_circle_outline, 'New playlist', () async {
              Navigator.pop(sheet);
              await showPlaylistEditor(context, thenAdd: trackIds);
            }),
            for (final pl in store.playlists.where((x) => !x.isMostPlayed))
              ListTile(
                // The playlist's own cover (Favorites: its heart cover) instead of a color dot.
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: PlaylistCover(playlist: pl, cacheWidth: 150),
                  ),
                ),
                title: Text(pl.displayName),
                subtitle: Text('${pl.trackIds.length} tracks',
                    style: const TextStyle(color: kMuted)),
                onTap: () async {
                  Navigator.pop(sheet);
                  final n = await store.addToPlaylist(pl, trackIds);
                  if (context.mounted) {
                    snack(context,
                        n == 0 ? 'Already in ${pl.displayName}' : 'Added to ${pl.displayName}');
                  }
                },
              ),
          ],
        ),
      ),
    ),
  );
}

/// Create or edit a playlist: name, theme color, cover from the gallery.
Future<void> showPlaylistEditor(BuildContext context,
    {Playlist? existing, List<String> thenAdd = const []}) async {
  if (existing == null) {
    await showCreatePlaylistSheet(context, thenAdd: thenAdd);
    return;
  }
  final store = context.read<LibraryStore>();
  final nameC = TextEditingController(text: existing.name);
  var color = existing.colorValue;
  String? pickedCover;

  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, setS) => AlertDialog(
        title: const Text('Edit playlist'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameC,
                readOnly: existing.isFavorites,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 18),
              const Text('Color', style: TextStyle(color: kMuted)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final v in kPlaylistColorValues)
                    GestureDetector(
                      onTap: () => setS(() => color = v),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Color(v),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: color == v ? Colors.white : Colors.transparent,
                            width: 3,
                          ),
                        ),
                        child: color == v
                            ? Icon(Icons.check,
                                size: 20,
                                color: v == 0xFFFFFFFF ? Colors.black : Colors.white)
                            : null,
                      ),
                    ),
                ],
              ),
              if (!existing.isFavorites) ...[
              const SizedBox(height: 14),
              TextButton.icon(
                onPressed: () async {
                  final path = await pickCoverImage(context);
                  if (path != null) setS(() => pickedCover = path);
                },
                icon: const Icon(Icons.image_outlined),
                label: Text(pickedCover == null
                    ? 'Cover from gallery'
                    : 'Cover selected'),
              ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Save')),
        ],
      ),
    ),
  );

  if (ok != true) return;

  await store.updatePlaylist(existing, name: nameC.text, colorValue: color);
  if (pickedCover != null && !existing.isFavorites) await store.setPlaylistCover(existing, pickedCover!);
  if (thenAdd.isNotEmpty) {
    await store.addToPlaylist(existing, thenAdd);
    if (context.mounted) snack(context, 'Added to ${existing.displayName}');
  }
}
