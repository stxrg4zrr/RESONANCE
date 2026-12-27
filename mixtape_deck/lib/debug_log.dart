import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_keys.dart';
import 'theme.dart';

// ===== DEBUG LOGGING (remove later) ==========================================
// Every [MEDIA_DBG] line is:
//   1. printed with debugPrint (adb logcat, if you ever have a PC),
//   2. kept in memory (last 4000 lines),
//   3. appended to a file in the app's private storage (survives a restart;
//      the end of the previous run is shown at the top of the log screen).
// Read it on the phone: Settings -> "Playback log".
/// Writes one line to the on-device log. Never throws.
void dlog(String m) => DebugLog.add(m);

class DebugLog {
  DebugLog._();

  static const int _maxLines = 4000;
  static const int _previousRunLines = 500;
  static const int _maxFileBytes = 1500000;

  /// All lines, oldest first.
  static final List<String> lines = <String>[];

  /// Increments whenever a line is added (the log screen listens to it).
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static File? _file;
  static bool _ready = false;
  static final StringBuffer _beforeInit = StringBuffer();

  static String _stamp() => DateTime.now().toIso8601String().substring(11, 23);

  /// Adds one line. Safe to call at any time, from anywhere, even before [init].
  static void add(String m) {
    try {
      final line = '${_stamp()} $m';
      debugPrint('[MEDIA_DBG] $line');
      lines.add(line);
      if (lines.length > _maxLines) {
        lines.removeRange(0, lines.length - _maxLines);
      }
      if (_ready && _file != null) {
        try {
          _file!.writeAsStringSync('$line\n', mode: FileMode.append);
        } catch (_) {}
      } else {
        _beforeInit.writeln(line);
      }
      revision.value++;
    } catch (_) {}
  }

  /// Opens the log file. Call once, early in main().
  static Future<void> init() async {
    if (_ready) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File(p.join(dir.path, 'media_debug.log'));
      final previous = <String>[];
      if (await f.exists()) {
        if (await f.length() > _maxFileBytes) {
          final old = File(p.join(dir.path, 'media_debug.old.log'));
          try {
            if (await old.exists()) await old.delete();
          } catch (_) {}
          try {
            await f.rename(old.path);
          } catch (_) {}
        } else {
          try {
            final all = await f.readAsLines();
            previous.addAll(all.length > _previousRunLines
                ? all.sublist(all.length - _previousRunLines)
                : all);
          } catch (_) {}
        }
      }
      // Lines written before init (app start) go after the previous run.
      final current = List<String>.of(lines);
      lines
        ..clear()
        ..addAll([
          if (previous.isNotEmpty) '===== END OF PREVIOUS RUN (older lines) =====',
          ...previous,
          '===== NEW RUN =====',
          ...current,
        ]);
      _file = f;
      try {
        f.writeAsStringSync('===== NEW RUN ${DateTime.now()} =====\n'
            '${_beforeInit.toString()}', mode: FileMode.append);
      } catch (_) {}
      _beforeInit.clear();
      _ready = true;
      revision.value++;
      add('log file: ${f.path}');
    } catch (e) {
      add('DebugLog.init FAILED: $e (log stays in memory only)');
    }
  }

  static String text({int? lastLines}) {
    final src = (lastLines != null && lines.length > lastLines)
        ? lines.sublist(lines.length - lastLines)
        : lines;
    return src.join('\n');
  }

  static Future<void> clear() async {
    lines.clear();
    try {
      await _file?.writeAsString('');
    } catch (_) {}
    add('log cleared');
  }

  /// Saves the whole log as a .txt file through Android's "save as" screen
  /// (pick Downloads). Returns the saved path, or null if cancelled / failed.
  static Future<String?> saveAsTxt() async {
    final stamp = DateTime.now()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(':', '-')
        .replaceAll('T', '_');
    final bytes = Uint8List.fromList(utf8.encode(text()));
    return FilePicker.platform.saveFile(
      dialogTitle: 'Save playback log',
      fileName: 'mixtape_media_log_$stamp.txt',
      type: FileType.any,
      bytes: bytes,
    );
  }

  static Future<void> copyToClipboard({int lastLines = 600}) =>
      Clipboard.setData(ClipboardData(text: text(lastLines: lastLines)));
}

// ===== Event-loop stall detector + background heartbeat =====================
// A periodic timer should fire on time. If it fires late, the app's main
// thread was frozen / throttled (phone power saving, heavy work). The old
// version ticked 4x per second even in the background, which wakes the CPU for
// nothing while the app is paused; now it ticks 4x per second only while the
// app is on screen and every 2 s in the background, and writes a "heartbeat"
// line every 30 s there. The heartbeat proves in the log that the app's Dart
// code was alive (and what the player was doing) while a media-card press
// seems to be ignored.
Timer? _stallTimer;
AppLifecycleState? _lifecycleNow;
DateTime _lastTick = DateTime.now();
DateTime _lastBeat = DateTime.now();
// Monotonic clock (does NOT count time while the phone's CPU sleeps), so the
// difference to the wall clock shows how much of a gap was the phone asleep.
final Stopwatch _mono = Stopwatch()..start();
int _lastMono = 0;

/// Set by main(): returns a one-line player snapshot for the heartbeat.
String Function()? heartbeatInfo;

bool get _inBackground =>
    _lifecycleNow == AppLifecycleState.paused ||
    _lifecycleNow == AppLifecycleState.hidden ||
    _lifecycleNow == AppLifecycleState.detached;

int get _tickMs => _inBackground ? 2000 : 250;

void _stallTick() {
  final now = DateTime.now();
  final mono = _mono.elapsedMilliseconds;
  final gap = now.difference(_lastTick).inMilliseconds;
  final monoGap = mono - _lastMono;
  final expected = _tickMs;
  _lastTick = now;
  _lastMono = mono;
  final slack = _inBackground ? 1500 : 550;
  if (gap > expected + slack) {
    final asleep = gap - monoGap;
    final why = asleep > 500
        ? 'phone CPU was asleep for ~${asleep}ms'
        : 'app code / thread was busy or throttled';
    dlog('EVENT LOOP STALL: ${gap}ms late '
        '(timer period ${expected}ms, lifecycle=$_lifecycleNow) -> $why');
  }
  if (_inBackground && now.difference(_lastBeat).inSeconds >= 30) {
    _lastBeat = now;
    String info = '';
    try {
      info = heartbeatInfo?.call() ?? '';
    } catch (_) {}
    dlog('heartbeat (background, Dart alive) $info');
  }
}

void _restartStallTimer() {
  _stallTimer?.cancel();
  _lastTick = DateTime.now();
  _lastMono = _mono.elapsedMilliseconds;
  _stallTimer =
      Timer.periodic(Duration(milliseconds: _tickMs), (_) => _stallTick());
}

void startStallWatch() {
  if (_stallTimer != null) return;
  _restartStallTimer();
}

/// Call on every lifecycle change: switches the timer between the fast
/// (on screen) and the slow (background) period.
void noteLifecycle(AppLifecycleState s) {
  final wasBackground = _inBackground;
  _lifecycleNow = s;
  if (_stallTimer != null && wasBackground != _inBackground) {
    _restartStallTimer();
  }
}

// ===== Log screen ============================================================

class DebugLogScreen extends StatefulWidget {
  const DebugLogScreen({super.key});

  @override
  State<DebugLogScreen> createState() => _DebugLogScreenState();
}

class _DebugLogScreenState extends State<DebugLogScreen> {
  int _marks = 0;

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Color _colorFor(String l) {
    if (l.contains('ERROR') ||
        l.contains('FAILED') ||
        l.contains('EXCEPTION') ||
        l.contains('STALL') ||
        l.contains('GIVING UP')) {
      return const Color(0xFFFF6B6B);
    }
    if (l.contains('RECOVER') || l.contains('REVERTED') || l.contains('=====')) {
      return kAmber;
    }
    if (l.contains('CMD ') || l.contains('MARK') || l.contains(' command ')) return kGreen;
    return const Color(0xFFD0D0D0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Playback log')),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'Test: play, pause from the card, leave the app, press play on '
              'the card and write down the clock time of each press. Come '
              'back here, tap Copy (or Save .txt) and send it. Lines starting '
              'with N come from the native player / media session.',
              style: TextStyle(color: kMuted, fontSize: 12),
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: DebugLog.revision,
              builder: (context, _, __) {
                final lines = DebugLog.lines;
                if (lines.isEmpty) {
                  return const Center(
                      child: Text('Log is empty.',
                          style: TextStyle(color: kMuted)));
                }
                // reverse: true keeps the newest line at the bottom.
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  itemCount: lines.length,
                  itemBuilder: (context, i) {
                    final l = lines[lines.length - 1 - i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1.5),
                      child: Text(
                        l,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          height: 1.25,
                          color: _colorFor(l),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.flag_outlined, size: 18),
                    label: const Text('Mark'),
                    onPressed: () {
                      _marks++;
                      dlog('===== MARK #$_marks (you tapped Mark) =====');
                    },
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy'),
                    onPressed: () async {
                      try {
                        await DebugLog.copyToClipboard();
                        _toast('Copied the last ${DebugLog.lines.length > 600 ? 600 : DebugLog.lines.length} '
                            'lines. Paste them into the chat.');
                      } catch (e) {
                        _toast('Copy failed: $e');
                      }
                    },
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.save_alt, size: 18),
                    label: const Text('Save .txt'),
                    onPressed: () async {
                      try {
                        final path = await DebugLog.saveAsTxt();
                        _toast(path == null
                            ? 'Save cancelled'
                            : 'Saved: $path');
                      } catch (e) {
                        _toast('Save failed ($e). Use Copy instead.');
                      }
                    },
                  ),
                  if (!Platform.isIOS) FilledButton.tonalIcon(
                    icon: const Icon(Icons.battery_saver, size: 18),
                    label: const Text('Battery'),
                    onPressed: () async {
                      final ok = await nativeBatteryExempt();
                      final what = ok ? 'already OFF' : 'ON, opening the allow prompt';
                      dlog('Battery button: optimisation is $what');
                      if (ok) {
                        _toast('Battery optimisation is already off for this app.');
                      } else {
                        await nativeRequestBatteryExemption();
                      }
                    },
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Clear'),
                    onPressed: () => DebugLog.clear(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
