#!/usr/bin/env bash
# Generates the Windows folder and applies the name and icon.
set -e
cd "$(dirname "$0")"
sed -i -E 's/^version:[[:space:]]*[^+[:space:]]+/version: 1.0.0/' pubspec.yaml
if [ ! -d windows ]; then
  flutter create --org com.mixtape --project-name mixtape_deck --platforms=windows _gen
  cp -r _gen/windows ./windows
  rm -rf _gen
fi
sed -i 's/L"mixtape_deck"/L"RESONANCE"/' windows/runner/main.cpp
sed -i -E 's/size\(1280, 720\)/size(1280, 800)/' windows/runner/main.cpp
sed -i 's/^  ios: false/  ios: false\n  windows:\n    generate: true\n    image_path: assets\/icon.png\n    icon_size: 256/' pubspec.yaml
# Smallest window size, so the layout can't be squashed.
sed -i 's/case WM_DPICHANGED: {/case WM_GETMINMAXINFO: {\n      auto info = reinterpret_cast<MINMAXINFO*>(lparam);\n      info->ptMinTrackSize = {900, 600};\n      return 0;\n    }\n    case WM_DPICHANGED: {/' windows/runner/win32_window.cpp
# This build has no android folder.
sed -i 's/^  android: true/  android: false/' pubspec.yaml
# audio_service_win still uses an old C++ header that newer compilers reject.
sed -i '/^project(/a add_definitions(-D_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)' windows/CMakeLists.txt
grep -q _SILENCE_EXPERIMENTAL windows/CMakeLists.txt
flutter pub get
dart run flutter_launcher_icons
