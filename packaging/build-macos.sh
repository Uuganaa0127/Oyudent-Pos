#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -eq 0 ]]; then
  flutter build macos --release
  app="build/macos/Build/Products/Release/oyudent_pos.app"
elif [[ $# -eq 1 ]]; then
  app="$1"
else
  echo "Usage: $0 [path-to-built-app]" >&2
  exit 2
fi
if [[ ! -f "$app/Contents/Info.plist" ]]; then
  echo "App bundle not found: $app" >&2
  exit 1
fi
mkdir -p build/installers
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Oyudent POS.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
output="build/installers/Oyudent-POS-$version.pkg"
components=$(mktemp)
trap 'rm -rf "$stage"; rm -f "$components"' EXIT
pkgbuild --analyze --root "$stage" "$components"
if /usr/libexec/PlistBuddy -c 'Print :0:BundleIsRelocatable' "$components" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$components"
else
  /usr/libexec/PlistBuddy -c 'Add :0:BundleIsRelocatable bool false' "$components"
fi
pkgbuild --root "$stage" --component-plist "$components" --install-location /Applications \
  --identifier com.oyudent.pos.installer --version "$version" "$output"
pkgutil --payload-files "$output" | awk '/Oyudent POS.app\/Contents\/MacOS\/oyudent_pos$/ {found=1} END {exit !found}'
echo "Installer ready: $output"
