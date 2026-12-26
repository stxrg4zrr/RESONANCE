#!/usr/bin/env bash
# Generates the iOS folder and applies icon, splash and permissions.
set -e
cd "$(dirname "$0")"
sed -i '' -E 's/^version:[[:space:]]*[^+[:space:]]+/version: 1.0.0/' pubspec.yaml
if [ ! -d ios ]; then
  flutter create --org com.mixtape --project-name mixtape_deck --platforms=ios _gen
  cp -R _gen/ios ./ios
  rm -rf _gen
fi
P=ios/Runner/Info.plist
pb() { /usr/libexec/PlistBuddy -c "$1" "$P"; }
set_key() { pb "Delete :$1" 2>/dev/null || true; pb "Add :$1 $2 $3"; }
set_key CFBundleDisplayName string RESONANCE
# Music keeps playing with the screen locked.
pb "Delete :UIBackgroundModes" 2>/dev/null || true
pb "Add :UIBackgroundModes array"
pb "Add :UIBackgroundModes:0 string audio"
set_key NSPhotoLibraryUsageDescription string "Pick cover art."
# Shows the app's folder in the Files app.
set_key UIFileSharingEnabled bool true
set_key LSSupportsOpeningDocumentsInPlace bool true
sed -i '' 's/^  ios: false/  ios: true\
  remove_alpha_ios: true/' pubspec.yaml
# This build has no android folder.
sed -i '' 's/^  android: true/  android: false/' pubspec.yaml
sed -i '' 's/^flutter_native_splash:/flutter_native_splash:\
  android: false/' pubspec.yaml
flutter pub get
dart run flutter_launcher_icons
dart run flutter_native_splash:create
