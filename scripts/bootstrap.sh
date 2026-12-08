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
flutter pub get
flutter doctor
