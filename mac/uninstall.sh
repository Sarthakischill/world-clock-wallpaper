#!/bin/bash
# Quits the wallpaper, stops it opening at login and removes the app. Leaves cities.js alone.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
name="World Clock Wallpaper"
target="$HOME/Applications/$name.app"
config="$HOME/Library/Application Support/$name"

"$here/quit.sh"
if [ -d "$target" ]; then
  "$target/Contents/MacOS/WorldClockWallpaper" --unregister-login \
    || echo "warning: could not remove the login item; check System Settings > General > Login Items" >&2
  "$target/Contents/MacOS/WorldClockWallpaper" --lock-screen off \
    || echo "warning: could not put your earlier wallpaper back; pick one in System Settings > Wallpaper" >&2
  pluginkit -r "$target/Contents/Extensions/WorldClockLockScreen.appex" 2>/dev/null || true
  rm -rf "$target" "$config/Lock Screen"
  echo "Removed $target"
else
  echo "$target is not installed"
fi
defaults delete local.worldclock.wallpaper 2>/dev/null || true
if [ -d "$config" ]; then
  echo "Your cities.js is still in: $config"
  echo "Delete that folder too if you do not want it."
fi
