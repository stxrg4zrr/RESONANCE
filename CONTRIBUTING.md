# Contributing to Resonance

Thanks for helping! Bug reports, ideas and pull requests are welcome.

## Reporting a bug
Open an issue with: your phone and Android version, what you did, what you expected, and the lines from **Settings → Playback log** for playback problems.

## Pull requests
1. Fork, then create a branch.
2. `cd mixtape_deck && bash setup.sh && flutter analyze`
3. Keep changes focused and describe what you tested on a real device.
4. Do not change the app version in `pubspec.yaml` (`3.0.0`), and keep `live_alert_id.txt` empty.

## Design rules
- Offline first: no new network calls without a clear reason and a visible setting.
- Playback logic belongs in the native service, not in Dart.
- Dark background, accent colour from `Accent` in `lib/theme.dart`, Poppins font.
