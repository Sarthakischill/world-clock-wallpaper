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
open "$target"
echo "Installed $target"
echo "City list: $HOME/Library/Application Support/$name/cities.js"
