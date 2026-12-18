import 'dart:async' show unawaited;
import 'dart:io' show File, Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import 'app_keys.dart';
import 'debug_log.dart';
import 'library_store.dart';
import 'lyrics_downloader.dart';
import 'player_controller.dart';
import 'playback_settings.dart';
import 'screens/home_screen.dart';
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

  // Android 13+: without this the lock-screen / quick-settings player stays hidden.
  WidgetsBinding.instance.addPostFrameCallback((_) async {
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
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const HomeScreen(),
    );
  }
}
