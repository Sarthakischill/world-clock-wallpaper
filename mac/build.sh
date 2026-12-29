#!/bin/bash
# Builds "mac/build/World Clock Wallpaper.app". WEB_DIR=<folder> bundles a different web folder.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
web="${WEB_DIR:-$here/../web}"
app="$here/build/World Clock Wallpaper.app"

[ -f "$web/cities.js" ] || { echo "error: $web/cities.js is missing" >&2; exit 1; }
[ -f "$web/index.html" ] || echo "warning: $web/index.html is missing, so this build only runs with --web" >&2

xcrun --find swiftc >/dev/null 2>&1 || {
  echo "Apple's developer tools are missing. Run this, wait for it to finish, then try again:" >&2
  echo "  xcode-select --install" >&2
  exit 1
}

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$here/Info.plist" "$app/Contents/Info.plist"
ditto --norsrc --noextattr "$web" "$app/Contents/Resources/web"
find "$app/Contents/Resources/web" -name .DS_Store -delete

xcrun swiftc -swift-version 6 -O -whole-module-optimization \
  -target "$(uname -m)-apple-macos14.0" -module-name WorldClockWallpaper -Xlinker -no_adhoc_codesign \
  -o "$app/Contents/MacOS/WorldClockWallpaper" "$here"/*.swift

# The lock screen part needs macOS 26, both to build and to run.
if [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]; then
  plugin="$app/Contents/Extensions/WorldClockLockScreen.appex"
  mkdir -p "$plugin/Contents/MacOS" "$plugin/Contents/Resources"
  cp "$here/lockscreen/Info.plist" "$plugin/Contents/Info.plist"
  sips -Z 640 "$here/../docs/preview.jpg" --out "$plugin/Contents/Resources/thumbnail.jpg" >/dev/null
  xcrun swiftc -swift-version 5 -O -whole-module-optimization -parse-as-library -application-extension \
    -target "$(uname -m)-apple-macos26.0" -module-name WorldClockLockScreen -Xlinker -no_adhoc_codesign \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -import-objc-header "$here/lockscreen/Bridge.h" \
    -o "$plugin/Contents/MacOS/WorldClockLockScreen" "$here"/lockscreen/*.swift
  codesign --force --sign - --timestamp=none --entitlements "$here/lockscreen/Sandbox.entitlements" "$plugin"
fi

codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "$app"
