import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../importer.dart' show isImportableFileName;
import '../library_store.dart';

/// Opens the system picker for .zip mixtapes, .mp4 videos and loose music files
/// (mp3, m4a, flac, ogg, opus, wav ...) and imports them. Music files become
/// tapes named after their album tag.
/// Handles big batches: files are processed one by one, each cached copy is
/// deleted right after it is extracted, and one bad zip never stops the rest.
Future<void> eatTape(BuildContext context) async {
  final store = context.read<LibraryStore>();
  final messenger = ScaffoldMessenger.of(context);
  if (store.importing) return;

  // Any file type: Android's picker greys out many music formats when the
  // list is limited to extensions. Files we cannot import are skipped below.
  final res = await FilePicker.platform.pickFiles(
    type: FileType.any,
    allowMultiple: true,
  );
  if (res == null) return;

  final picked = res.files.where((f) => f.path != null).toList();
  final zips = picked
      .where((f) => isImportableFileName(f.name))
      .map((f) => MapEntry(f.path!, f.name))
      .toList();
  final unsupported = picked.length - zips.length;
  if (zips.isEmpty) {
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {}
    messenger.showSnackBar(const SnackBar(
        content: Text('Pick .zip tapes, videos or music files (mp3, m4a, flac, ogg ...).')));
    return;
  }

  final result = await store.importZips(zips);
  try {
    await FilePicker.platform.clearTemporaryFiles();
  } catch (_) {}

  messenger.hideCurrentSnackBar();
  final extra = <String>[
    if (result.duplicates > 0)
      '${result.duplicates} already in your library (skipped)',
    if (unsupported > 0) '$unsupported unsupported file(s) skipped',
  ];
  if (result.failures.isEmpty && result.warnings.isEmpty) {
    final base = result.ok == 1 ? 'Tape added' : '${result.ok} tapes added';
    messenger.showSnackBar(SnackBar(
      content: Text(extra.isEmpty ? base : '$base, ${extra.join(', ')}'),
    ));
  } else if (context.mounted) {
    final lines = <String>[
      if (extra.isNotEmpty) extra.join('\n'),
      if (result.failures.isNotEmpty)
        'Could not import (the rest was imported fine):\n\n'
            '${result.failures.join('\n\n')}',
      if (result.warnings.isNotEmpty)
        'Added, but some files inside were skipped:\n\n'
            '${result.warnings.join('\n\n')}',
    ];
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(result.failures.isEmpty
            ? '${result.ok} added'
            : '${result.ok} added, ${result.failures.length} failed'),
        content: SingleChildScrollView(
          child: Text(lines.join('\n\n')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK')),
        ],
      ),
    );
  }
}
