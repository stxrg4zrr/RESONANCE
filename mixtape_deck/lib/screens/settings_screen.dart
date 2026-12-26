import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../debug_log.dart';
import '../library_store.dart';
import '../lyrics_downloader.dart';
import '../models.dart';
import '../playlist_files.dart';
import '../widgets/sleep_timer_sheet.dart';
import 'playback_settings_screen.dart';
import '../theme.dart';
import '../widgets/color_ribbons.dart';
import '../widgets/cover_image.dart';
import '../widgets/eat_tape.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  /// Backup: all lyrics in one file, saved wherever the user picks
  /// (Android's "save as" screen, like a download).
  Future<void> _exportLyrics(BuildContext context) async {
    final store = context.read<LibraryStore>();
    final messenger = ScaffoldMessenger.of(context);
    final json = await store.lyricsBackupJson();
    if (json == null) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Nothing to back up yet (no lyrics or artist pictures).')));
      return;
    }
    try {
      final stamp = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Save lyrics backup',
        fileName: 'resonance_lyrics_$stamp.json',
        type: FileType.any,
        bytes: Uint8List.fromList(utf8.encode(json)),
      );
      if (saved != null) {
        messenger.showSnackBar(const SnackBar(content: Text('Lyrics backup saved')));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not save the backup: $e')));
    }
  }

  /// Restore: pick the backup file. Songs that match (artist + tape + title)
  /// get their lyrics, also tapes that are imported later.
  Future<void> _importLyrics(BuildContext context) async {
    final store = context.read<LibraryStore>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.any);
      final path = res?.files.single.path;
      if (path == null) return;
      final text = utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
      final (total, matched, pics) =
          await store.restoreLyricsBackup(text.startsWith('\uFEFF') ? text.substring(1) : text);
      final parts = <String>[
        if (total > 0)
          'Restored $total lyrics ($matched already match songs in your library)',
        if (pics > 0)
          '${total > 0 ? 'and ' : 'Restored '}$pics artist ${pics == 1 ? 'picture' : 'pictures'}',
      ];
      messenger.showSnackBar(SnackBar(
          content: Text(parts.isEmpty
              ? 'That backup has nothing in it.'
              : '${parts.join(' ')}.')));
    } on FormatException {
      messenger.showSnackBar(const SnackBar(
          content: Text('That file is not a RESONANCE lyrics backup.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not restore: $e')));
    } finally {
      await FilePicker.platform.clearTemporaryFiles();
    }
  }

  void _downloadLyrics(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    final dl = context.read<LyricsDownloader>();
    if (dl.running) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Lyrics are already being downloaded.')));
      return;
    }
    final n = dl.start();
    messenger.showSnackBar(SnackBar(
        content: Text(n == 0
            ? 'Every song already has lyrics.'
            : 'Looking up lyrics for $n songs...')));
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final dl = context.watch<LyricsDownloader>();
    // an expired queue (7 h) is cleared after this frame
    WidgetsBinding.instance.addPostFrameCallback((_) => dl.refresh());
    final queue = dl.queuedAlbums;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.add_circle, color: kOrange),
              title: const Text('Eat a tape',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: store.importing ? null : () => eatTape(context),
            ),
          ),
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.headphones_rounded, color: kOrange),
              title: const Text('Playback settings',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              trailing: const Icon(Icons.chevron_right, color: kMuted),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const PlaybackSettingsScreen())),
            ),
          ),
          const SleepTimerTile(),
          if (Platform.isWindows)
            Card(
              color: kCard,
              child: ListTile(
                leading: Icon(Icons.keyboard, color: kOrange),
                title: const Text('Keyboard shortcuts',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (d) => AlertDialog(
                    title: const Text('Keyboard shortcuts'),
                    content: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final k in const [
                            ['Space', 'Play / pause'],
                            ['Left / Right', 'Back / forward 5 s'],
                            ['Ctrl + Left / Right', 'Previous / next'],
                            ['Ctrl + Up / Down', 'Volume'],
                            ['Ctrl + F', 'Search'],
                            ['Ctrl + O', 'Import tapes'],
                            ['M', 'Mute'],
                            ['Esc / mouse Back', 'Go back'],
                            ['Right-click', 'More options'],
                          ])
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(children: [
                                Expanded(
                                    child: Text(k[0],
                                        style: const TextStyle(fontWeight: FontWeight.w700))),
                                Expanded(child: Text(k[1])),
                              ]),
                            ),
                        ],
                      ),
                    ),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(d), child: const Text('OK')),
                    ],
                  ),
                ),
              ),
            ),
          Card(
            color: kCard,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.palette_outlined, color: kOrange),
                      const SizedBox(width: 16),
                      const Text('App color',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ColorRibbons(onPick: store.setAccent),
                ],
              ),
            ),
          ),
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.album, color: kOrange),
              title: Text('${store.count} tapes  ·  ${store.trackCount} tracks'),
            ),
          ),
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.upload_rounded, color: kOrange),
              title: const Text('Export lyrics',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => _exportLyrics(context),
            ),
          ),
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.download_rounded, color: kOrange),
              title: const Text('Import lyrics',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => _importLyrics(context),
            ),
          ),
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.playlist_add_check_rounded, color: kOrange),
              title: const Text('Export playlists',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => backupPlaylists(context),
            ),
          ),
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.playlist_add_rounded, color: kOrange),
              title: const Text('Import playlists (M3U)',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => importPlaylists(context),
            ),
          ),
                Card(
                  color: kCard,
                  margin: const EdgeInsets.only(bottom: 4),
                  child: ListTile(
                    leading: Icon(Icons.cloud_download_rounded, color: kOrange),
                    title: const Text('Download lyrics',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    onTap: () => _downloadLyrics(context),
                  ),
                ),
                if (queue.isNotEmpty)
                  Card(
                    color: kCard,
                    margin: const EdgeInsets.only(bottom: 4),
                    child: ListTile(
                      leading: Icon(Icons.delete_outline_rounded, color: kOrange),
                      title: const Text('Delete queue',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                      // works while the download is still running: it stops
                      // the download at once and clears the queue
                      onTap: () {
                        final wasRunning = dl.deleteQueue();
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(wasRunning
                                ? 'Download stopped, queue deleted'
                                : 'Queue deleted')));
                      },
                    ),
                  ),
              ]),
            ),
          ),
          // The queue can hold hundreds of tapes: build only the rows on screen.
          if (queue.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverFixedExtentList(
                itemExtent: 52,
                delegate: SliverChildBuilderDelegate(
                  (_, i) => RepaintBoundary(child: _QueueRow(album: queue[i], dl: dl)),
                  childCount: queue.length,
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
          Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.bug_report_outlined, color: kOrange),
              title: const Text('Playback log',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              trailing: const Icon(Icons.chevron_right, color: kMuted),
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DebugLogScreen())),
            ),
          ),
          const Card(
            color: kCard,
            child: ListTile(
              leading: Icon(Icons.cloud_off, color: kGreen),
              title: Text('Fully offline'),
            ),
          ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

/// One tape of the lyrics queue: name, a spinner while its songs are being
/// looked up, and "[songs with lyrics] out of [songs on the tape]".
class _QueueRow extends StatelessWidget {
  const _QueueRow({required this.album, required this.dl});

  final Album album;
  final LyricsDownloader dl;

  @override
  Widget build(BuildContext context) {
    final (done, total) = dl.progressOf(album);
    final working = dl.isWorking(album);
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 36,
              height: 36,
              child: CoverImage(path: album.coverPath, cacheWidth: 120),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(album.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 18,
            height: 18,
            child: working
                ? CircularProgressIndicator(strokeWidth: 2.4, color: kOrange)
                : Icon(done >= total ? Icons.check_circle : Icons.circle_outlined,
                    size: 18, color: done >= total ? kGreen : kMuted),
          ),
          const SizedBox(width: 10),
          Text('$done out of $total',
              style: const TextStyle(color: kMuted, fontSize: 13)),
        ],
      ),
    );
  }
}
