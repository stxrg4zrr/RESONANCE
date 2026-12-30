import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../models.dart';
import 'cover_image.dart';

/// Custom cover, else the app icon (Favorites: first track's cover / heart tile).
class PlaylistCover extends StatelessWidget {
  const PlaylistCover({super.key, required this.playlist, this.cacheWidth = 400});

  final Playlist playlist;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    // Favorites always uses its fixed cover; it cannot be changed.
    if (playlist.isFavorites) {
      return Image.asset('assets/favorites_cover.jpg', fit: BoxFit.cover);
    }
    // Most played: the cover of the song that is played the most.
    if (playlist.isMostPlayed) {
      if (playlist.trackIds.isNotEmpty) {
        final r = context.read<LibraryStore>().ref(playlist.trackIds.first);
        final c = r?.album.coverPath;
        if (c != null && File(c).existsSync()) {
          return CoverImage(path: c, cacheWidth: cacheWidth);
        }
      }
      return Image.asset('assets/playlist_default.jpg', fit: BoxFit.cover);
    }
    final cp = playlist.coverPath;
    if (cp != null && File(cp).existsSync()) {
      return CoverImage(path: cp, cacheWidth: cacheWidth);
    }
    if (!playlist.isFavorites) {
      // Default art = the app icon.
      return Image.asset('assets/playlist_default.jpg', fit: BoxFit.cover);
    }
    if (playlist.trackIds.isNotEmpty) {
      final r = context.read<LibraryStore>().ref(playlist.trackIds.first);
      if (r != null && r.album.coverPath != null) {
        return CoverImage(path: r.album.coverPath, cacheWidth: cacheWidth);
      }
    }
    final c = Color(playlist.colorValue);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [c, const Color(0xFF111111)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(
          playlist.isFavorites ? Icons.favorite_rounded : Icons.queue_music_rounded,
          color: Colors.white,
          size: 44,
        ),
      ),
    );
  }
}

/// The same picture [PlaylistCover] shows, for code that paints it itself.
ImageProvider playlistCoverProvider(BuildContext context, Playlist x) {
  if (x.isFavorites) return const AssetImage('assets/favorites_cover.jpg');
  var path = x.coverPath;
  if (x.isMostPlayed && x.trackIds.isNotEmpty) {
    path = context.read<LibraryStore>().ref(x.trackIds.first)?.album.coverPath;
  }
  return path != null && File(path).existsSync()
      ? FileImage(File(path))
      : const AssetImage('assets/playlist_default.jpg') as ImageProvider;
}
