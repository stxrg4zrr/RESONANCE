import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_keys.dart';
import '../widgets/pc_controls.dart';
import '../library_store.dart';
import '../theme.dart';
import '../widgets/bottom_deck.dart';
import '../widgets/create_playlist_sheet.dart';
import '../widgets/dithered_background.dart';
import '../widgets/eat_tape.dart';
import '../widgets/expandable_fab_menu.dart';
import '../widgets/import_ring.dart';
import 'artists_tab.dart';
import 'playlists_tab.dart';
import 'settings_screen.dart';
import 'tapes_tab.dart';
import 'video_tab.dart';
import 'vinyls_screen.dart';
import '../widgets/fade_route.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  bool _searching = false;
  bool _fabOpen = false; // the "+" menu (Import Files / Create Playlist)
  bool _showTabs = true; // Tapes / Playlists / Artists / Videos row

  static const _names = ['Tapes', 'Playlists', 'Artists', 'Videos'];

  void _escSearch() {
    if (_searching) _closeSearch();
  }

  void _openSearch() => setState(() => _searching = true);

  @override
  void initState() {
    super.initState();
    pcSearch.addListener(_openSearch);
    pcCloseSearch.addListener(_escSearch);
  }

  @override
  void dispose() {
    pcSearch.removeListener(_openSearch);
    pcCloseSearch.removeListener(_escSearch);
    super.dispose();
  }

  void _closeSearch() {
    setState(() => _searching = false);
    context.read<LibraryStore>().setQuery('');
    FocusManager.instance.primaryFocus?.unfocus();
  }

  // Back button: close the search first; otherwise go to the background
  // (never close the app, so the music keeps playing).
  void _onBack(bool didPop, Object? result) {
    if (didPop) return;
    if (_fabOpen) {
      setState(() => _fabOpen = false);
    } else if (_searching) {
      _closeSearch();
    } else {
      moveAppToBack();
    }
  }

  // Hide the tab row while scrolling down; bring it back only at the very top.
  bool _onScroll(ScrollNotification n) {
    if (Platform.isWindows) return false; // tabs stay put on PC
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is! ScrollUpdateNotification && n is! ScrollEndNotification) {
      return false;
    }
    final px = n.metrics.pixels;
    if (_showTabs) {
      if (px > 30 && n.metrics.maxScrollExtent > 260 && mounted) {
        setState(() => _showTabs = false);
      }
    } else if (px <= 0.5 && mounted) {
      setState(() => _showTabs = true);
    }
    return false;
  }

  static const Widget _title = Text(
    'RESONANCE',
    maxLines: 1,
    style: TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w900,
      letterSpacing: 0,
      color: Colors.white,
    ),
  );

  Widget _tabRow() {
    return SizedBox(
      height: 30,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (var i = 0; i < _names.length; i++) ...[
            GestureDetector(
              onTap: () => setState(() => _tab = i),
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _tab == i ? kChipOrange : kChip,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _names[i],
                  style: const TextStyle(
                    fontFamily: 'Roboto',
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          // Vinyls opens full screen (it is not one of the list tabs).
          GestureDetector(
            onTap: () => Navigator.of(context)
                .push(fadePageRoute<void>((_) => const VinylsScreen())),
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: kChip,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Vinyls',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final bottomInset = MediaQuery.of(context).padding.bottom;

    // Rotated phone: little height, so the tabs share the title's row.
    final size = MediaQuery.of(context).size;
    final rotated = !Platform.isWindows && size.width > size.height;

    return DitheredBackground(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: _onBack,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(17, 8, 4, 0),
                      child: Row(
                        children: [
                          if (!rotated)
                            Expanded(
                              child: Transform.scale(
                                scaleX: 1.4,
                                alignment: Alignment.centerLeft,
                                child: _title,
                              ),
                            )
                          else ...[
                            SizedBox(
                              width: 180,
                              child: Transform.scale(
                                scaleX: 1.4,
                                alignment: Alignment.centerLeft,
                                child: _title,
                              ),
                            ),
                            Expanded(child: _tabRow()),
                          ],
                          IconButton(
                            color: kTopIcon,
                            icon: Icon(_searching ? Icons.close : Icons.search),
                            onPressed: () {
                              if (_searching) {
                                _closeSearch();
                              } else {
                                setState(() => _searching = true);
                              }
                            },
                          ),
                          IconButton(
                            color: kTopIcon,
                            icon: const Icon(Icons.settings),
                            onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                    builder: (_) => const SettingsScreen())),
                          ),
                        ],
                      ),
                    ),
                    if (_searching)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                        child: SizedBox(
                          height: 40,
                          child: TextField(
                            autofocus: true,
                            onChanged: store.setQuery,
                            style: const TextStyle(fontSize: 15),
                            decoration: InputDecoration(
                              hintText: 'Search title or artist',
                              prefixIcon: const Icon(Icons.search, size: 20),
                              filled: true,
                              fillColor: kChip,
                              contentPadding: EdgeInsets.zero,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (!rotated) ClipRect(
                      child: AnimatedAlign(
                        alignment: Alignment.topCenter,
                        heightFactor: _showTabs ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(height: 24),
                            _tabRow(),
                          ],
                        ),
                      ),
                    ),
                    if (store.importing)
                      ImportRing(
                        progress: store.progress ?? 0,
                        name: store.importName,
                        done: store.importDone,
                        total: store.importTotal,
                        onSkip: store.skipCurrent,
                      ),
                    Expanded(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _onScroll,
                        child: IndexedStack(
                          index: _tab,
                          children: [
                            const TapesTab(),
                            const PlaylistsTab(),
                            const ArtistsTab(),
                            const VideoTab(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                // "+" menu: dimmed backdrop + pills. Sits above the list and
                // below the bottom deck (so the "+" / "X" button stays on top).
                Positioned.fill(
                  child: ExpandableFabMenu(
                    isOpen: _fabOpen,
                    bottom: bottomInset + 82,
                    onClose: () => setState(() => _fabOpen = false),
                    importEnabled: !store.importing,
                    onImportFiles: () => eatTape(context),
                    onCreatePlaylist: () => showCreatePlaylistSheet(context),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: BottomDeck(
                    fabOpen: _fabOpen,
                    onPlus: () => setState(() => _fabOpen = !_fabOpen),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
