# World Clock Wallpaper

A live desktop wallpaper for the Mac: a satellite map of the Earth, lit by where the sun is right now.

![The wallpaper, with evening over India and morning over the Americas](docs/preview.jpg)

- Daylight, sunrise, sunset and night move across the map in real time, with city lights on the night side.
- Austin, Mumbai and Manila always show their time. You can change which cities do.
- Hover over any of the 91 cities to see its local time and how far it is from yours. Hover over a country to see its name.
- Works on every display. It redraws once a minute and pauses when it is covered.

![Hovering over New York](docs/hover.jpg)

## Install

You need a Mac with macOS 14 (Sonoma) or later.

1. Open **Terminal** and install Apple's developer tools. Skip this if you already have Xcode 16 or later.

   ```sh
   xcode-select --install
   ```

   Click **Install** in the window that appears and wait for it to finish.

2. Download and install the wallpaper:

   ```sh
   git clone https://github.com/Sarthakischill/world-clock-wallpaper.git
   cd world-clock-wallpaper
   ./mac/install.sh
   ```

   The app is built on your own Mac, so there is no security warning to click through. It goes in the Applications folder inside your home folder, and starts straight away.

3. To start it every time you log in, click the **globe icon** in the menu bar and choose **Open at login**.

To see the hover labels, move the pointer over an empty part of the desktop.

### If something goes wrong

| What you see | What to do |
| --- | --- |
| "Apple's developer tools are missing" | Run `xcode-select --install`, wait for it to finish, then run `./mac/install.sh` again. |
| Errors about the Swift version | Update the tools in System Settings > General > Software Update. You need Swift 6, which comes with Xcode 16 or later. |
| No globe icon | The menu bar may be full. Quit another menu bar app to make room. |

## Choose your cities

Click the globe icon and choose **Edit cities…**. Save the file and the map updates by itself.

Each line is one city:

```js
{"name":"Austin","country":"United States","tz":"America/Chicago","lat":30.27,"lon":-97.74,"always":"left"},
```

- `tz` is the city's name in the [time zone list](https://en.wikipedia.org/wiki/List_of_tz_database_time_zones). Daylight saving is handled for you.
- `always` keeps the time on the map without hovering. Its value is where the time sits: `"left"`, `"right"`, `"below left"` or `"below right"`. Leave it out for hover only.

Your list is kept in `~/Library/Application Support/World Clock Wallpaper/cities.js`. Updating the app does not change it.

## Lock screen (optional, macOS 26 or later)

Click the globe icon and choose **Show on lock screen**. The map becomes your Mac's wallpaper, so it shows on the lock screen too, and updates every minute while the locked screen is lit.

Choose it again to go back: your earlier wallpaper returns. Quitting the app does the same, because the times would stop being right without it.

- When you open the lid, the last picture can show for a moment before the current one replaces it.
- After a restart, the first login screen comes up before any app can run, so the map is not live there.
- This part uses a private macOS interface, so a macOS update could break it. If it does, turn it off; the desktop map does not depend on it.

## Hide desktop icons (optional)

This hides the icons on every screen. The files stay in your Desktop folder.

```sh
defaults write com.apple.finder CreateDesktop -bool false; killall Finder
```

To bring them back:

```sh
defaults delete com.apple.finder CreateDesktop; killall Finder
```

## Update or remove

```sh
git pull && ./mac/install.sh   # update
./mac/uninstall.sh             # remove
```

To switch back to your normal wallpaper without removing anything, use **Show my normal wallpaper** in the globe menu.

## How it works

- `web/` is the wallpaper itself, a plain web page with no build step. `lib/earth.js` draws the Earth in WebGL, `lib/time.js` works out the sun's position and local times, and `app.js` handles labels and hovering.
- `mac/` is a small Swift app that shows that page behind the desktop icons on each display.
- `mac/lockscreen/` is a small wallpaper extension. macOS does not let apps draw on the lock screen, so the app saves a picture of the map and the extension shows it.
- `tests/` covers the sun and time calculations. Run them with `node --test tests/`.

To render a picture without installing anything:

```sh
./mac/build.sh
"mac/build/World Clock Wallpaper.app/Contents/MacOS/WorldClockWallpaper" --snapshot out.png --size 2560x1440 --scale 1
```

The clouds are a fixed satellite picture that drifts slowly. They are not live weather.

## Credits

- Daytime Earth: NASA Blue Marble Next Generation. City lights: NASA Black Marble 2016.
- Borders and city positions: [Natural Earth](https://www.naturalearthdata.com), using its India point-of-view borders.
- Clouds and elevation: images from [three-globe](https://github.com/vasturiano/three-globe) (MIT, © Vasco Asturiano).
- The lock screen extension builds on how [Phosphene](https://github.com/kageroumado/phosphene) and [LiveWall](https://github.com/olchu/livewall) talk to macOS (both MIT, see `THIRD_PARTY_NOTICES.md`).
- Typeface: [Anek Latin](https://github.com/EkType/Anek) (SIL Open Font License, included in `web/fonts`).
