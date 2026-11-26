#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# == 0 ]]; then
  flutter build macos --release
  app="build/macos/Build/Products/Release/oyudent_pos.app"
else
  app="$1"
fi
mkdir -p build/installers
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Oyudent POS.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
output="build/installers/Oyudent-POS-$version.pkg"
components=$(mktemp)
trap 'rm -rf "$stage"; rm -f "$components"' EXIT
cat > "$components" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><array><dict>
<key>RootRelativeBundlePath</key><string>Oyudent POS.app</string>
<key>BundleIsRelocatable</key><false/>
<key>BundleIsVersionChecked</key><true/>
<key>BundleHasStrictIdentifier</key><true/>
<key>BundleOverwriteAction</key><string>upgrade</string>
</dict></array></plist>
PLIST
pkgbuild --root "$stage" --component-plist "$components" --install-location /Applications \
  --identifier com.oyudent.pos.installer --version "$version" "$output"
pkgutil --payload-files "$output" | awk '/Oyudent POS.app\/Contents\/MacOS\/oyudent_pos$/ {found=1} END {exit !found}'
echo "Installer ready: $output"
