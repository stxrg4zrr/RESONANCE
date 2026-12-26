#!/usr/bin/env bash
# The app version is locked at 1.0.0: every build puts it back, even if an
# update changed pubspec.yaml. The build number after "+" is left alone.
sed -i -E 's/^version:[[:space:]]*[^+[:space:]]+/version: 1.0.0/' "$(dirname "$0")/pubspec.yaml"
# Generates the Android platform folder and applies: manifest (background audio),
# adaptive icon, dark splash screen, packages.
set -e

# Make every plugin compile against a recent Android SDK.
mkdir -p ~/.gradle/init.d
cat > ~/.gradle/init.d/sdk.gradle <<'GRADLE'
allprojects {
  afterEvaluate { p ->
    def a = p.extensions.findByName('android')
    if (a != null) {
      a.compileSdk = 36
      try { a.lint.checkReleaseBuilds = false } catch (Throwable ignored) {}
      try { a.lint.abortOnError = false } catch (Throwable ignored) {}
    }
  }
}
GRADLE

# Maven Central sometimes answers "429 Too Many Requests" to GitHub's shared
# servers. Use Google's mirror of Maven Central first, keep the normal
# repositories as backup, and let Gradle retry downloads a few more times.
cat > ~/.gradle/init.d/mirror.gradle <<'GRADLE'
def mirror = 'https://maven-central.storage-download.googleapis.com/maven2/'
beforeSettings { settings ->
  try {
    // The mirror goes first. The Gradle Plugin Portal must stay in the list:
    // when a build declares no plugin repositories, Gradle only uses the
    // portal by default, and adding just the mirror would remove it.
    settings.pluginManagement.repositories {
      maven { url = uri(mirror) }
      gradlePluginPortal()
    }
  } catch (Throwable ignored) {}
}
allprojects {
  try {
    buildscript.repositories { maven { url = uri(mirror) } }
    repositories { maven { url = uri(mirror) } }
  } catch (Throwable ignored) {}
}
GRADLE
cat >> ~/.gradle/gradle.properties <<'PROPS'
systemProp.org.gradle.internal.repository.max.retries=8
systemProp.org.gradle.internal.repository.initial.backoff=2000
PROPS

if [ ! -d android ]; then
  flutter create --org com.mixtape --project-name mixtape_deck --platforms=android _gen
  cp -r _gen/android ./android
  rm -rf _gen
fi

# The Android Gradle Plugin version that "flutter create" writes into
# android/settings.gradle(.kts) is sometimes one that is not published yet
# ("Plugin com.android.application version X was not found"). Check that exact
# version on Google's Maven; if it is missing, use the newest released
# (non alpha / beta / rc) version of the SAME major version instead.
fix_agp_version() {
  local f=android/settings.gradle.kts
  [ -f "$f" ] || f=android/settings.gradle
  [ -f "$f" ] || { echo "AGP check: no settings.gradle found"; return 0; }
  local cur
  cur=$(sed -nE 's/.*com\.android\.application"\)? *version *"([0-9.]+)".*/\1/p' "$f" | head -1)
  [ -n "$cur" ] || { echo "AGP check: could not read the version from $f"; return 0; }
  local g=https://dl.google.com/dl/android/maven2/com/android
  # A version is usable only if BOTH the plugin marker and the real AGP
  # library are downloadable (a plain GET, not HEAD, like Gradle does).
  agp_ok() {
    curl -fs --retry 3 -o /dev/null "$g/application/com.android.application.gradle.plugin/$1/com.android.application.gradle.plugin-$1.pom" &&
    curl -fs --retry 3 -o /dev/null "$g/tools/build/gradle/$1/gradle-$1.pom"
  }
  if agp_ok "$cur"; then
    echo "AGP $cur exists - keeping it"
    return 0
  fi
  echo "AGP $cur is NOT downloadable - looking for the newest one that is"
  local major=${cur%%.*} v best=""
  for v in $(curl -fs --retry 3 "$g/application/com.android.application.gradle.plugin/maven-metadata.xml" \
      | sed -nE 's#.*<version>([0-9]+\.[0-9]+\.[0-9]+)</version>.*#\1#p' \
      | grep -E "^$major\." | sort -Vr); do
    [ "$v" = "$cur" ] && continue
    if agp_ok "$v"; then best=$v; break; fi
  done
  if [ -n "$best" ]; then
    echo "AGP: using $best instead of $cur"
    sed -i -E "s/(com\.android\.application\"\)? *version *\")$cur/\1$best/" "$f"
  else
    echo "AGP: no downloadable $major.x version found - leaving $cur"
  fi
  grep -n "com.android.application" "$f" || true
}
fix_agp_version || true

cat > android/app/src/main/AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools">
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>
    <application
        android:label="RESONANCE"
        android:name="${applicationName}"
        android:icon="@mipmap/ic_launcher">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTop"
            android:taskAffinity=""
            android:theme="@style/LaunchTheme"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode"
            android:hardwareAccelerated="true"
            android:windowSoftInputMode="adjustResize">
            <meta-data
                android:name="io.flutter.embedding.android.NormalTheme"
                android:resource="@style/NormalTheme" />
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>
        <!-- Tape Eater design: a native Media3 service owns the ExoPlayer AND the
             MediaSession, so the system media card talks to the player directly
             (no round trip through Dart). -->
        <service
            android:name=".PlaybackService"
            android:exported="true"
            android:foregroundServiceType="mediaPlayback">
            <intent-filter>
                <action android:name="androidx.media3.session.MediaSessionService" />
            </intent-filter>
        </service>
        <meta-data
            android:name="flutterEmbedding"
            android:value="2" />
    </application>
    <queries>
        <intent>
            <action android:name="android.intent.action.PROCESS_TEXT"/>
            <data android:mimeType="text/plain"/>
        </intent>
    </queries>
</manifest>
XML

find android/app/src/main -name 'MainActivity.*' -delete
rm -f android/app/src/main/kotlin/com/mixtape/mixtape_deck/TaskRemovedService.kt
mkdir -p android/app/src/main/kotlin/com/mixtape/mixtape_deck
# Native player (Tape Eater design): PlaybackService (ExoPlayer + MediaSession),
# PlayerBridge (Flutter <-> service), MainActivity, NativeLog. Sources live in native/.
cp native/*.kt android/app/src/main/kotlin/com/mixtape/mixtape_deck/

# Media3 (same version as Tape Eater).
for f in android/app/build.gradle.kts android/app/build.gradle; do
  if [ -f "$f" ] && ! grep -q "media3-session" "$f"; then
    cat >> "$f" <<'DEPS'

dependencies {
    implementation("androidx.media3:media3-exoplayer:1.8.0")
    implementation("androidx.media3:media3-session:1.8.0")
}
DEPS
  fi
done

# Turn off Android's release "lint vital" check (it crashed the build; it is not needed for an APK).
for f in android/app/build.gradle.kts android/app/build.gradle; do
  if [ -f "$f" ] && ! grep -q "checkReleaseBuilds" "$f"; then
    cat >> "$f" <<'LINT'

android {
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
}
LINT
  fi
done

# Lock screen / quick settings player: the release build used to strip the
# notification icon (it is only referenced by name), so Android refused to show
# the media notification. Turn the shrinkers off and keep the icon explicitly.
for f in android/app/build.gradle.kts; do
  if [ -f "$f" ] && ! grep -q "isShrinkResources" "$f"; then
    cat >> "$f" <<'SHRINK'

android {
    buildTypes {
        getByName("release") {
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}
SHRINK
  fi
done
if [ -f android/app/build.gradle ] && ! grep -q "shrinkResources" android/app/build.gradle; then
  cat >> android/app/build.gradle <<'SHRINK'

android {
    buildTypes {
        release {
            minifyEnabled false
            shrinkResources false
        }
    }
}
SHRINK
fi
# OPTIONAL (see live_alert_id.txt): ColorOS "Live Alerts" shows the music capsule only for
# music apps whose PACKAGE NAME is on a system whitelist. If LIVE_ALERT_ID is set
# (see build.yml), the app is built with that package name (the Kotlin code and
# namespace stay the same). It installs as a separate app.
# The id is read from live_alert_id.txt (next to this script), because the GitHub
# workflow in your repo does not pass settings. Empty file / no file = normal app id.
if [ -z "${LIVE_ALERT_ID:-}" ] && [ -f live_alert_id.txt ]; then
  LIVE_ALERT_ID="$( (grep -v '^#' live_alert_id.txt || true) | tr -d ' \r\n')"
fi
if [ -n "${LIVE_ALERT_ID:-}" ] && [ -f android/app/build.gradle.kts ]; then
  cat >> android/app/build.gradle.kts <<LIVE
android {
    defaultConfig {
        applicationId = "${LIVE_ALERT_ID}"
    }
}
LIVE
  echo "applicationId set to ${LIVE_ALERT_ID}"
fi
mkdir -p android/app/src/main/res/raw
cat > android/app/src/main/res/raw/keep.xml <<'KEEP'
<?xml version="1.0" encoding="utf-8"?>
<resources xmlns:tools="http://schemas.android.com/tools"
    tools:keep="@drawable/ic_notification,@mipmap/ic_launcher*"
    tools:shrinkMode="lax" />
KEEP

# Small monochrome icon for the media notification (lock screen / quick settings).
mkdir -p android/app/src/main/res/drawable
cat > android/app/src/main/res/drawable/ic_notification.xml <<'ICON'
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
  <path
      android:fillColor="#FFFFFFFF"
      android:pathData="M12,3v10.55c-0.59,-0.34 -1.27,-0.55 -2,-0.55 -2.21,0 -4,1.79 -4,4s1.79,4 4,4 4,-1.79 4,-4V7h4V3h-6z"/>
</vector>
ICON

# Sign every build with the same key (signing.keystore). Without this each
# GitHub run makes a new random key, and Android refuses to install the new APK
# over the old one. Never delete or replace that file.
test -f signing.keystore || { echo "signing.keystore is missing"; exit 1; }
test -f android/app/build.gradle.kts || { echo "build.gradle.kts not found, cannot set signing"; exit 1; }
if ! grep -q "signing.keystore" android/app/build.gradle.kts; then
  cat >> android/app/build.gradle.kts <<'SIGN'

android {
    signingConfigs {
        getByName("debug") {
            storeFile = file("../../signing.keystore")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
    }
}
SIGN
fi

flutter pub get
dart run flutter_launcher_icons
dart run flutter_native_splash:create

echo ""
echo "Done. Now run:  flutter build apk --release"
