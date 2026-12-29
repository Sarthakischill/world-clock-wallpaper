#!/bin/bash
# Builds the app, replaces any copy in ~/Applications and starts it. cities.js is never touched.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
name="World Clock Wallpaper"
built="$here/build/$name.app"
target="$HOME/Applications/$name.app"

"$here/build.sh"
[ -f "$built/Contents/Resources/web/index.html" ] || { echo "error: the build has no web/index.html, not installing" >&2; exit 1; }

"$here/quit.sh"
mkdir -p "$HOME/Applications"
rm -rf "$target.new"
ditto "$built" "$target.new"
rm -rf "$target"
mv "$target.new" "$target"
# If the map is on the lock screen, have macOS load the new version of that part.
if "$target/Contents/MacOS/WorldClockWallpaper" --lock-screen status | grep -q ' on$'; then
  "$target/Contents/MacOS/WorldClockWallpaper" --lock-screen on || true
fi
open "$target"
echo "Installed $target"
echo "City list: $HOME/Library/Application Support/$name/cities.js"
