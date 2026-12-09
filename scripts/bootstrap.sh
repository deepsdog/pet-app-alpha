#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v flutter >/dev/null || { echo 'Install Flutter SDK first.'; exit 1; }
# Generate native platform scaffolds only when missing, without replacing app source.
if [[ ! -d android || ! -d ios ]]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  flutter create --platforms=android,ios --org com.qodetech --project-name petaround "$tmp/petaround"
  for platform in android ios; do
    if [[ ! -d "$platform" ]]; then cp -R "$tmp/petaround/$platform" .; fi
  done
  if [[ ! -f .metadata ]]; then cp "$tmp/petaround/.metadata" .; fi
fi
# Display name shown to users (package/bundle IDs stay unchanged until approved).
APP_NAME="Kumpaw"
if [[ -f android/app/src/main/AndroidManifest.xml ]]; then
  sed -i.bak -E "s/android:label=\"[^\"]*\"/android:label=\"$APP_NAME\"/" android/app/src/main/AndroidManifest.xml && rm -f android/app/src/main/AndroidManifest.xml.bak
fi
if [[ -f ios/Runner/Info.plist ]]; then
  APP_NAME="$APP_NAME" perl -0pi -e 's#(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)#${1}$ENV{APP_NAME}${2}#' ios/Runner/Info.plist
fi
flutter pub get
flutter doctor
