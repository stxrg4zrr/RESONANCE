import 'dart:io';
import 'dart:async' show unawaited;
import 'dart:io' show File, FileMode, Platform;
import 'dart:ui' show PlatformDispatcher, PointerDeviceKind;

import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import 'app_keys.dart';
import 'debug_log.dart';
import 'desktop_split.dart';
import 'library_store.dart';
import 'lyrics_downloader.dart';
import 'player_controller.dart';
import 'playback_settings.dart';
import 'screens/home_screen.dart';
import 'widgets/pc_controls.dart' show pcBack;
import 'theme.dart';
import 'utils.dart';
import 'widgets/dithered_background.dart';

// Kept in a variable so it is not garbage-collected.
AppLifecycleListener? _lifecycleLogger;

/// What the phone did to this app while it was away: why the previous process
/// ended (Android 11+), whether battery optimisation is on, and the last lines
/// of the native log (service / media session), which also records the media
/// card presses that arrived while the app screen was closed.
Future<void> _logStartupDiagnostics() async {
  try {
    for (final l in await nativeExitReasons()) {
      dlog('previous process ended: $l');
    }
    final exempt = await nativeBatteryExempt();
    final what = exempt
        ? 'OFF (app may run in background)'
        : 'ON (phone may freeze the app in background)';
    dlog('battery optimisation: $what');
    final dir = await getApplicationSupportDirectory();
    final f = File(p.join(dir.path, 'media_native.log'));
    if (await f.exists()) {
      final lines = await f.readAsLines();
      final tail = lines.length > 120 ? lines.sublist(lines.length - 120) : lines;
      dlog('===== NATIVE LOG (last ${tail.length} lines, before this start) =====');
      for (final l in tail) {
        dlog('N* $l');
      }
      dlog('===== END NATIVE LOG =====');
    }
  } catch (e) {
    dlog('startup diagnostics FAILED: $e');
  }
}

/// Imports the sample tape, opens it, plays it and writes down what happened.
Future<void> _selfTest(String zip, LibraryStore store, PlayerController player) async {
  final out = File(Platform.environment['RESONANCE_RESULT'] ?? 'selftest.txt');
  try {
    final r = await store.importZips([MapEntry(zip, 'Demo Tape.zip')]);
    await out.writeAsString('import ok=${r.ok} failed=${r.failures}\n');
    await Future<void>.delayed(const Duration(seconds: 15)); // first screenshot
    final album = store.albums.first;
    splitAlbum.value = album;
    await out.writeAsString('opened\n', mode: FileMode.append);
    // Not awaited: a build machine with no sound card may never finish loading.
    unawaited(player.playAlbum(album, 0));
    await Future<void>.delayed(const Duration(seconds: 8));
    await out.writeAsString(
        'playback: playing=${player.playing} '
        'position=${player.livePosition.inMilliseconds}ms\n',
        mode: FileMode.append);
  } catch (e, st) {
    await out.writeAsString('FAILED: $e\n$st\n', mode: FileMode.append);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // ===== DEBUG LOGGING (remove later) =====
  // On-device log (Settings -> Playback log): open the file first so nothing
  // from this run is lost, then make any uncaught error visible in it.
  await DebugLog.init();
  PlatformDispatcher.instance.onError = (Object e, StackTrace st) {
    dlog('UNCAUGHT ERROR: $e\n$st');
    return true;
  };
  FlutterError.onError = (d) => dlog('FLUTTER ERROR: ${d.exceptionAsString()}');
  dlog('app start (final67, native Media3 player) os=${Platform.operatingSystemVersion}');
  startStallWatch(); // logs "EVENT LOOP STALL" if the app freezes > 0.8 s
  _lifecycleLogger = AppLifecycleListener(
    onStateChange: (AppLifecycleState s) {
      dlog('app lifecycle -> $s');
      noteLifecycle(s); // fast timer on screen, slow + heartbeat in background
    },
  );
  // ===== END DEBUG LOGGING =====
  // Build the smooth background in the background while the rest starts up.
  DitheredGradientCache.precache();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  await Hive.initFlutter();
  await prepareDefaultCover();
  final store = await LibraryStore.open();

  // The player itself runs in the native PlaybackService; this is only its
  // remote control. Created here (not lazily) so it is listening to the
  // service from the first moment.
  final player = PlayerController(store);
  heartbeatInfo = player.describe;
  if (Platform.isWindows) {
    final pc = await Hive.openBox('pc'); // remembers the volume
    await player.setVolume((pc.get('volume', defaultValue: 1.0) as num).toDouble());
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LibraryStore>.value(value: store),
        ChangeNotifierProvider<PlayerController>.value(value: player),
        ChangeNotifierProvider<PlaybackSettings>(create: (_) => PlaybackSettings()),
        ChangeNotifierProvider<LyricsDownloader>(create: (_) => LyricsDownloader(store)),
      ],
      child: const TapeEaterApp(),
    ),
  );

  unawaited(_logStartupDiagnostics());

  // Build-server self-test: only runs when RESONANCE_DEMO names a sample zip.
  final demo = Platform.environment['RESONANCE_DEMO'];
  if (Platform.isWindows && demo != null) unawaited(_selfTest(demo, store, player));

  // Android 13+: without this the lock-screen / quick-settings player stays hidden.
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (!Platform.isAndroid) return;
    try {
      final st = await Permission.notification.status;
      if (!st.isGranted) await Permission.notification.request();
    } catch (_) {}
  });
}

class TapeEaterApp extends StatelessWidget {
  const TapeEaterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RESONANCE',
      scaffoldMessengerKey: messengerKey,
      navigatorKey: navKey,
      builder: (context, child) => Listener(
        onPointerDown: (e) {
          if (Platform.isWindows && e.buttons & kBackMouseButton != 0) pcBack();
        },
        child: child,
      ),
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      scrollBehavior: const MaterialScrollBehavior()
          .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      home: Platform.isWindows ? const DesktopSplit() : const HomeScreen(),
    );
  }
}
