import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../library_store.dart';
import '../models.dart';
import '../player_controller.dart';
import '../theme.dart';
import '../widgets/bottom_deck.dart';
import '../widgets/cover_picker.dart';
import '../widgets/cover_image.dart';
import '../widgets/fade_route.dart';
import '../widgets/menus.dart';
import '../widgets/sort_menu.dart';
import 'album_screen.dart';

/// Inside an artist: round cover, name, "N tapes", Play / Shuffle and the
/// artist's TAPES (not songs). The colored glow at the top follows the app
/// color. Pin / play / shuffle also live in the "..." button of the bottom bar.
class ArtistScreen extends StatefulWidget {
  const ArtistScreen({super.key, required this.artistKey});

  final String artistKey;

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  bool _newest = false; // false = by album name
  bool _desc = false;

  List<Album> _sorted(ArtistGroup g) {
    final list = List<Album>.of(g.albums);
    list.sort((a, b) {
      final c = _newest
          ? b.addedAt.compareTo(a.addedAt)
          : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return _desc ? -c : c;
    });
    return list;
  }

  void _sortMenu(BuildContext anchor) {
    showSortMenu(
      anchor,
      labels: const ['Album', 'Recently Added'],
      selected: _newest ? 1 : 0,
      descending: _desc,
      onPick: (i) => setState(() => _newest = i == 1),
      onDirection: (d) => setState(() => _desc = d),
    );
  }

  Future<void> _pickCover(ArtistGroup g) async {
    final store = context.read<LibraryStore>();
    final path = await pickCoverImage(context);
    if (path != null) await store.setArtistCover(g.key, path);
  }

  void _coverSheet(ArtistGroup g) {
    final store = context.read<LibraryStore>();
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.image_outlined, color: kOrange),
              title: const Text('Change picture'),
              onTap: () {
                Navigator.pop(sheet);
                _pickCover(g);
              },
            ),
            if (g.customCover != null)
              ListTile(
                leading: Icon(Icons.restart_alt_rounded, color: kOrange),
                title: const Text("Use first tape's cover"),
                onTap: () {
                  Navigator.pop(sheet);
                  store.resetArtistCover(g.key);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _roundBtn(IconData icon, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
            color: Color(0x22FFFFFF),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 24, color: Colors.white),
        ),
      );

  Widget _action(Widget icon, String text, VoidCallback? onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 6),
              Text(text,
                  style: TextStyle(
                      fontFamily: kPoppins,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: kChipOrange)),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final pl = context.read<PlayerController>();
    final g = store.artistByKey(widget.artistKey);

    if (g == null) {
      // every tape of this artist was deleted
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.of(context).maybePop();
      });
      return const SizedBox.shrink();
    }

    final refs = store.tracksOfArtist(g);
    final albums = _sorted(g);
    final n = albums.length;
    final topPad = MediaQuery.of(context).padding.top;
    return DetailShell(
      deck: BottomDeck(
        showProgress: true,
        onDots: () => showModalBottomSheet<void>(
          context: context,
          builder: (sheet) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: Icon(Icons.image_outlined, color: kOrange),
                  title: const Text('Change picture'),
                  onTap: () {
                    Navigator.pop(sheet);
                    _coverSheet(g);
                  },
                ),
                ListTile(
                  leading: Icon(g.pinned ? Icons.push_pin_outlined : Icons.push_pin,
                      color: kOrange),
                  title: Text(g.pinned ? 'Unpin' : 'Pin to top'),
                  onTap: () {
                    Navigator.pop(sheet);
                    store.toggleArtistPin(g.key);
                  },
                ),
                if (refs.isNotEmpty) ...[
                  ListTile(
                    leading: Icon(Icons.play_arrow_rounded, color: kOrange),
                    title: const Text('Play'),
                    onTap: () {
                      Navigator.pop(sheet);
                      pl.playQueue(refs, 0);
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.shuffle_rounded, color: kOrange),
                    title: const Text('Shuffle'),
                    onTap: () {
                      Navigator.pop(sheet);
                      pl.playQueue(refs, 0, shuffleOn: true);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        clipBehavior: Clip.none,
        children: [
          // soft background behind the top of the page: the artist's picture,
          // small, dim and fading into black. Same dimming for every cover
          // (bright covers no longer flood the screen).
          Positioned(
            left: 0,
            right: 0,
            top: -topPad,
            height: 440 + topPad,
            child: IgnorePointer(
              child: ClipRect(
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x73FFFFFF), // ~45% visible at the top
                      Color(0x33FFFFFF), // ~20% around the middle
                      Color(0x00FFFFFF), // gone (pure black) at the bottom
                    ],
                    stops: [0.0, 0.5, 1.0],
                  ).createShader(rect),
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(
                        sigmaX: 6, sigmaY: 6, tileMode: TileMode.clamp),
                    child: SizedBox.expand(
                      child: CoverImage(path: g.cover, cacheWidth: 500),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    _roundBtn(Icons.chevron_left_rounded,
                        () => Navigator.of(context).maybePop()),
                    const Spacer(),
                    Builder(
                      builder: (btn) =>
                          _roundBtn(Icons.sort_rounded, () => _sortMenu(btn)),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 130),
                  children: [
                    const SizedBox(height: 4),
                    Center(
                      child: SizedBox(
                        width: 170,
                        height: 170,
                        child: GestureDetector(
                          onTap: () => _coverSheet(g),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CoverImage(path: g.cover, cacheWidth: 600),
                                Positioned(
                                  right: 10,
                                  bottom: 10,
                                  child: Container(
                                    width: 32,
                                    height: 32,
                                    decoration: const BoxDecoration(
                                      color: Color(0x99000000),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.edit_rounded,
                                        size: 17, color: Colors.white),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        g.name,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontFamily: kPoppins,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: Colors.white),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$n ${n == 1 ? 'tape' : 'tapes'}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontFamily: kPoppins,
                          fontSize: 17,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF8E8E93)),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _action(
                          Icon(Icons.play_arrow_rounded, size: 36, color: kChipOrange),
                          'Play',
                          refs.isEmpty ? null : () => pl.playQueue(refs, 0),
                        ),
                        const SizedBox(width: 30),
                        _action(
                          Icon(Icons.shuffle_rounded, size: 30, color: kChipOrange),
                          'Shuffle',
                          refs.isEmpty
                              ? null
                              : () => pl.playQueue(refs, 0, shuffleOn: true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final a in albums)
                      GestureDetector(
                        key: ValueKey<String>(a.id),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.of(context)
                            .push(fadeRoute<void>((_) => AlbumScreen(album: a))),
                        onLongPress: () => showAlbumMenu(context, a),
                        onSecondaryTap: () => showAlbumMenu(context, a),
                        child: Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: 64,
                                  height: 64,
                                  child: CoverImage(path: a.coverPath, cacheWidth: 220),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      a.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontFamily: kPoppins,
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${a.tracks.length} ${a.tracks.length == 1 ? 'track' : 'tracks'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontFamily: kPoppins,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF8E8E93)),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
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
