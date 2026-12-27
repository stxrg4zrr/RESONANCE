import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Lets non-UI code (the player) show a snackbar.
final GlobalKey<ScaffoldMessengerState> messengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Lets PC keys and the mouse back button go back from any screen.
final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

const MethodChannel _appChannel = MethodChannel('mixtapezz/app');

/// Sends the app to the background instead of closing it, so music keeps playing.
Future<void> moveAppToBack() async {
  try {
    await _appChannel.invokeMethod<void>('moveToBack');
  } catch (_) {
    await SystemNavigator.pop();
  }
}

/// Why Android ended the previous process(es) of this app (Android 11+).
Future<List<String>> nativeExitReasons() async {
  try {
    final r = await _appChannel.invokeListMethod<String>('exitReasons');
    return r ?? const <String>[];
  } catch (e) {
    return <String>['exitReasons unavailable: $e'];
  }
}

/// True when the phone's battery optimisation is switched off for this app.
Future<bool> nativeBatteryExempt() async {
  try {
    return (await _appChannel.invokeMethod<bool>('batteryExempt')) ?? false;
  } catch (_) {
    return false;
  }
}

/// Opens Android's "let this app run in the background" prompt.
Future<void> nativeRequestBatteryExemption() async {
  try {
    await _appChannel.invokeMethod<bool>('requestBatteryExemption');
  } catch (_) {}
}
