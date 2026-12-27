# Building Resonance

## The easy way: GitHub Actions
1. Fork or push this repo to GitHub.
2. Open **Actions → Build APK → Run workflow** (it also runs on every push).
3. When it finishes, download the **RESONANCE-apk** artifact.

The workflow installs Java 17 and Flutter (stable), runs `setup.sh`, builds the release APK and retries up to four times if Maven rate-limits GitHub's servers.

## On your computer
Requirements: Flutter (stable), Java 17, Android SDK.

```bash
cd mixtape_deck
bash setup.sh                 # generates android/, copies native/*.kt, adds Media3
flutter build apk --release
```

Output: `mixtape_deck/build/app/outputs/flutter-apk/app-release.apk`

`setup.sh` is what turns the Flutter project into the full app: manifest (background audio, `INTERNET` for lyrics search), adaptive icon, dark splash screen, Media3 dependencies, and the Kotlin files from `native/`. Run it again after a clean checkout.

## Live Alerts experiment (`live_alert_id.txt`)
ColorOS shows its music capsule only for apps on a system whitelist. `live_alert_id.txt` holds the application id the build gets.

- **Empty file:** normal app id, normal build. **Use this for anything you publish.**
- **A package id:** installs as a *separate* app with that id; your library is not copied.

Do not publish builds that use another app's package id. Keep the file empty in the public repo.

On `main`, if the file has an id, GitHub Actions also builds a separate `livealert` artifact for your own phone. It is not attached to the release.

## Troubleshooting
- **Maven 429 errors:** `setup.sh` already adds a Google mirror and retries; re-run the build.
- **Playback problems:** `Settings → Playback log`, then open an issue with the lines.
