<p align="center">
  <a href="assets/brand/app-icon-512.png"><img src="assets/brand/app-icon-256.png" width="128" alt="Resonance" /></a>
</p>

# Resonance

**Your mixtapes. Offline. Gapless. Yours.**
An offline-first mixtape player for Android. No login, no cloud, no scanning of your phone.

[![Build APK](https://img.shields.io/github/actions/workflow/status/stxrg4zrr/RESONANCE/build.yml?style=flat-square&label=build)](https://github.com/stxrg4zrr/RESONANCE/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/stxrg4zrr/RESONANCE?style=flat-square&color=1890FF)](https://github.com/stxrg4zrr/RESONANCE/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/stxrg4zrr/RESONANCE/total?style=flat-square&color=1890FF)](https://github.com/stxrg4zrr/RESONANCE/releases)
![Platform](https://img.shields.io/badge/Android-8%2B-3DDC97?style=flat-square)
![Flutter](https://img.shields.io/badge/Flutter-02569B?style=flat-square&logo=flutter&logoColor=white)
![Media3](https://img.shields.io/badge/native%20player-Media3-555?style=flat-square)
[![License](https://img.shields.io/badge/license-MIT-2ecc71?style=flat-square)](LICENSE)

[**⬇ Download**](https://github.com/stxrg4zrr/RESONANCE/releases/latest) · [Build it yourself](BUILD.md) · [How it works](ARCHITECTURE.md) · [Contributing](CONTRIBUTING.md)

[![Resonance: tapes, now playing and audiomod](https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/assets/brand/banner.png)](https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/assets/brand/banner.png)

Resonance plays **tapes**: the `.zip` albums you feed it. Eat a tape and it becomes a tape on the shelf, with cover, artist and track list read from the files' own tags. Playback runs in a **native Media3 service**, so the lock screen, the notification and your Bluetooth buttons control the real player, and the **gapless (0 ms)** transition between songs is always on. Everything stays on your phone, in a clear dark interface with an accent colour you pick.

Free, open source, no ads, no accounts, no tracking.

## ✨ Why Resonance

|                              |                                                                                                                                                                  |
|------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| 🔒 **Truly offline**         | No login, no cloud, no scanning. The library holds only the tapes you eat, and nothing leaves your phone (the one exception is the optional in-app lyrics search). |
| 📼 **Tapes from zips**       | Import `.zip` albums, videos or loose music files (mp3, m4a, flac, ogg, opus, wav and more). A tape that fails to import is skipped, never a hang.                 |
| ⏭ **Gapless, always**        | A 0 ms gapless native player (ExoPlayer + MediaSession). Optional **crossfade** from 1 to 12 s and **mono audio**.                                                |
| 🎛 **Audiomod**              | Speed, pitch, a live bass / mids / highs spectrum, a 60 s loudness graph, bass boost, volume boost, tape mode, presets.                                           |
| 🎤 **Lyrics**                | Per-song lyrics with a lyrics bubble, search on lrclib.net inside the app, upload or edit by hand, export and import one `.json` backup.                           |
| 🎶 **Playlists**             | Favorites, **Most played** (top 100, counted natively, even with the screen off), your own playlists, M3U / M3U8 export and import.                                |
| 🌙 **Sleep timer**           | 10 / 20 / 30 / 60 min or custom, or "play last one to end". Runs inside the playback service, so it works with the screen off.                                    |
| 🎨 **Your colour**           | Default Resonance blue `#1890FF`, or any of 12 palette families × 10 shades. Everything recolours.                                                               |
| 🖼 **Cover tools**           | Pick a cover, or enhance it to 4K with the bundled [`upscale4k.py`](https://github.com/stxrg4zrr/RESONANCE/blob/main/mixtape_deck/tools/upscale4k.py) (optional AI model).                                                    |
| 🧰 **Debuggable**            | `Settings → Playback log` shows Dart lines and native lines (prefix `N`) side by side.                                                                           |

## 📸 Screenshots

> The images below are illustrative renders of each screen with sample data. Replace them with real phone screenshots in [`docs/screenshots`](https://github.com/stxrg4zrr/RESONANCE/tree/main/docs/screenshots) (same file names) whenever you like.

|                                                                |                                                                  |
|:--------------------------------------------------------------:|:----------------------------------------------------------------:|
| <img src="https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/docs/screenshots/tapes.png" width="300" />           | <img src="https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/docs/screenshots/now-playing.png" width="300" />       |
| **Tapes** — your shelf, with a mini player                     | **Now Playing** — tap the artist to open them                    |
| <img src="https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/docs/screenshots/audiomod.png" width="300" />        | <img src="https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/docs/screenshots/lyrics.png" width="300" />            |
| **Audiomod** — speed, pitch, spectrum, boosts                  | **Lyrics** — upload, search, modify                              |
| <img src="https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/docs/screenshots/playlists.png" width="300" />       | <img src="https://raw.githubusercontent.com/stxrg4zrr/RESONANCE/main/docs/screenshots/settings.png" width="300" />          |
| **Playlists** — Favorites, Most played, yours                  | **Settings** — backups, playback, sleep timer                    |

## ⬇ Download

Open the [**latest release**](https://github.com/stxrg4zrr/RESONANCE/releases/latest), download `app-release.apk`, open it on your phone and allow *Install unknown apps* for your browser or file manager when Android asks.

Prefer to build it? Fork this repo and run the **Build APK** workflow in the *Actions* tab (no computer setup needed), or follow [BUILD.md](BUILD.md).

## 📼 Eating your first tape

1. Open **Settings → Eat a tape** (or tap the **+** button on the Tapes tab).
2. Pick one or more `.zip` albums, or loose music files.
3. Watch the import ring fill. Each album becomes a tape with its cover, artist and tracks.

Loose files work too: songs sharing an album tag become one tape named after that tag, and a song with no album tag becomes its own tape. Importing more songs of an album you already have adds them to that tape, and the same file twice is skipped.

## 🎶 Playlists, M3U and backups

- **Export one playlist:** long-press it, or open its menu, then *Export (M3U / M3U8)*.
- **Export several:** *Settings → Export playlists*, pick which ones (one gives a `.m3u8`, several give one `.zip`).
- **Import:** *Settings* or the *Playlists* tab, using `.m3u`, `.m3u8` or the backup `.zip`.
- The files list songs, not audio, so import your tapes first, then the playlists.
- **Lyrics backup:** *Settings → Export lyrics / Import lyrics*. Songs are matched by artist + tape + title, so a backup works after a reinstall and for tapes you import later.

## 🧠 How it works

- **Native player.** Playback lives in a Media3 `PlaybackService` (ExoPlayer + MediaSession). Flutter is only a remote control over a method channel (`native/PlayerBridge.kt`), so the system media card and Bluetooth buttons drive the real player.
- **Gapless and crossfade.** Songs chain with 0 ms gaps; a short-lived second player plays the tail of the old song when crossfade is on.
- **Play counts and the sleep timer** run in the service, so they keep working with the screen off or the app closed.
- **Levels without a microphone.** The glow and the spectrum read a pass-through audio processor (`native/LevelMeter.kt`), so Resonance never asks for microphone access.
- **Self-healing.** Speed changes are throttled, and a watchdog restarts a frozen player (logged as `STALL detected`).

Deep dive: [ARCHITECTURE.md](ARCHITECTURE.md).

## 🛠 Build from source

```bash
git clone https://github.com/stxrg4zrr/RESONANCE
cd RESONANCE/mixtape_deck
bash setup.sh
flutter build apk --release
```

The APK lands in `build/app/outputs/flutter-apk/app-release.apk`. Prerequisites and troubleshooting: [BUILD.md](BUILD.md).

```
mixtape_deck/
├─ lib/            Flutter UI and app logic (screens, widgets, importer, library store)
├─ native/         Kotlin: PlaybackService, PlayerBridge, LevelMeter, PlayCounts, ...
├─ assets/         icons, covers, Poppins font
├─ tools/          upscale4k.py (optional cover enhancer)
├─ setup.sh        generates the Android project and wires in the native code
└─ .github/        Build APK workflow
```

## ❓ FAQ

**Is it really free?**
Yes. No ads, no trial, no account, no analytics.

**Does Resonance scan my phone for music?**
No. The library holds only the tapes you eat. That is the point.

**Why does it need the internet permission?**
Only for *Search lyrics* (lrclib.net, shown inside the app). Playback and your library never touch the network.

**Can I turn off gapless?**
There is no switch: gapless (0 ms) is always on in the native player.

**The player stopped after I dragged speed or pitch.**
Speed changes are throttled and a watchdog restarts a frozen player. If it still happens, open an issue with the lines from *Settings → Playback log*.

**What are Live Alerts?**
An experiment for ColorOS (the capsule at the top of the screen), controlled by `live_alert_id.txt`. Leave the file empty for the normal app. See [BUILD.md](BUILD.md) before touching it.

## 🤝 Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). If Resonance is useful to you, **a ⭐ on this repo helps others find it.**

## 📄 License

[MIT](LICENSE) for Resonance's own code. The bundled Poppins font is under the SIL Open Font License; dependencies keep their own licenses.
