#!/bin/bash
# Quits every running copy of the wallpaper and waits until it is gone.
pattern='/World Clock Wallpaper\.app/Contents/MacOS/WorldClockWallpaper'
pkill -TERM -U "$(id -u)" -f "$pattern" || exit 0
for _ in $(seq 50); do
  pgrep -U "$(id -u)" -f "$pattern" >/dev/null || exit 0
  sleep 0.1
done
pkill -KILL -U "$(id -u)" -f "$pattern"
sleep 0.2
