# Architecture

```
┌──────────────── Flutter (Dart) ────────────────┐      ┌──────────── Android (Kotlin) ────────────┐
│ screens/  widgets/  library_store  importer    │      │ PlaybackService  (Media3 ExoPlayer +      │
│ player_controller.dart  ── remote control ─────┼─────▶│   MediaSession, sleep timer, crossfade)   │
│ playback_settings  lyrics  m3u                 │ chan │ PlayerBridge      (method channel)        │
└────────────────────────────────────────────────┘      │ PlayCounts  LevelMeter  MonoAudioProcessor│
                                                        │ PlaybackPrefs     NativeLog               │
                                                        └───────────────────────────────────────────┘
```

## Native player
Playback runs in `native/PlaybackService.kt`. The system media card, lock screen, notification and Bluetooth buttons talk to that player directly. `lib/player_controller.dart` is only a remote control over the `mixtapezz/player` method channel (`native/PlayerBridge.kt`).

## Library
`lib/library_store.dart` keeps tapes, playlists and lyrics (Hive). `lib/importer.dart` reads zips, videos and loose music files, extracts audio in a separate step so one failing tape is skipped instead of hanging, and reads tags with `audio_metadata_reader`.

## Settings
Playback settings (play with other apps, crossfade, mono) and audiomod values are stored natively in `PlaybackPrefs.kt` and read by the service, so they apply with the app closed.

## Levels
`LevelMeter.kt` is a pass-through audio processor. `LevelsFeed` (`lib/widgets/glow_visualizer.dart`) polls `getLevels` for the glow, spectrum and loudness graph. No microphone permission.

## Play counts
`PlayCounts.kt` counts a play after 30 s (or half of a short song) inside the service. The "Most played" playlist is the top 100.

## Debugging
`debug_log.dart` plus `NativeLog.kt` feed `Settings → Playback log` (native lines are prefixed `N`).
