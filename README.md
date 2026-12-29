# Live Earth

A free, open source live wallpaper for macOS. It shows a world map with day and night as they are right now.

![Live Earth wallpaper](docs/screenshot.jpg)

## Features

- **Real sun and moon:** both sit over the place on Earth where they are directly overhead, and the moon shows its current phase
- **Day and night:** a golden sunrise/sunset line, twilight bands, seasonal changes at the poles, and city lights at night
- **12:00 AM line:** a moving line showing where a new date is starting
- **Cities:** local time and current temperature
- **Animation:** twinkling stars, a glowing sun, and passing comets (stars and comets are decorative)
- **Light on battery:** it pauses when the desktop is covered or the screen is off, and slows down on battery power

## Requirements

- A Mac with Apple silicon (M1 or later)
- macOS 14 Sonoma or later

## Download and install

You build the app on your own Mac from this code. It takes about a minute.

1. **Install Apple's free command line tools**, if you don't have them or Xcode. Open **Terminal** and run:

   ```bash
   xcode-select --install
   ```

2. **Download the code:**

   ```bash
   git clone https://github.com/satyanarayana19/live-earth-wallpaper.git
   cd live-earth-wallpaper
   ```

   Or, without git: click the green **Code** button at the top of this page, choose **Download ZIP**, open it, then type `cd ` in Terminal, drag the folder in, and press Return.

3. **Build the app:**

   ```bash
   bash build.sh
   ```

4. **Move it to Applications and start it:**

   ```bash
   mv "build/Live Earth.app" /Applications/
   open "/Applications/Live Earth.app"
   ```

To update later, quit Live Earth, move the old copy to the Trash, then download and build again.

## Using it

No window opens. The map appears behind your desktop icons, and a **globe icon** appears in the menu bar. Click the icon to:

| Option | What it does |
|---|---|
| Pause / Resume | Stops or restarts the animation |
| Twinkling Stars, Comets, Glowing Sun | Turns each effect on or off |
| City Times | Shows or hides the cities |
| Midnight Line | Shows or hides the 12:00 AM line |
| Temperatures | Shows or hides temperatures |
| Start at Login | Starts the wallpaper when you log in |
| Quit Live Earth | Turns it off and brings back your normal wallpaper |

The lock screen keeps your normal wallpaper.

## Uninstall

1. Click the globe icon and untick **Start at Login** if it is on.
2. Choose **Quit Live Earth**.
3. Move **Live Earth** from Applications to the Trash.

## Privacy

There is no account, tracking or analytics. The map, sun and moon work offline.

Temperatures come from [Open-Meteo](https://open-meteo.com/) about every 30 minutes. The app sends only the fixed positions of the cities on the map, never your location. As with any website, the service can see your IP address. Turn off **Temperatures** to stop these requests.

## For developers

### Change the cities

Edit the lists near the top of `Sources/Renderer.swift`, then run `bash build.sh` again:

- `cities` show a name, time and temperature
- `indianCities` show a name and temperature only

### Project layout

| Path | Contents |
|---|---|
| `Sources/Astronomy.swift` | Sun and moon positions, moon phase |
| `Sources/Shaders.swift` | How the map, light, stars and sun are drawn |
| `Sources/Renderer.swift` | Borders, city labels and the midnight line |
| `Sources/Weather.swift` | Temperatures |
| `Sources/main.swift` | The app, its menu and power saving |
| `Resources/` | Prepared map data |
| `tools/` | Scripts that made the map data |

### Test without changing your wallpaper

```bash
APP="build/Live Earth.app/Contents/MacOS/LiveEarth"
"$APP" --positions 2026-12-29T04:11:00Z                    # sun and moon positions
"$APP" --render preview.png --date 2026-06-21T12:00:00Z    # picture for any moment
"$APP" --render preview.png --weather                      # picture with temperatures
```

### Remake the map data

`Resources` is ready to use. To remake it, download the files below, then run `tools/borders.py` and `tools/textures.swift`:

- NASA Blue Marble, December: `world.topo.bathy.200412.3x5400x2700.jpg`
- NASA Black Marble 2016: `BlackMarble_2016_3km.jpg`
- NASA CGI Moon Kit: `lroc_color_poles_1k.jpg`, used unchanged as `moon.jpg`
- Natural Earth: `ne_10m_admin_0_countries_ind.geojson`

## Accuracy

- Sun and moon positions matched NASA JPL Horizons to within about 0.02° on the three dates tested.
- Temperatures are weather model estimates and can differ from a local reading.
- Countries choose their own time zones, so a city's clock can differ a little from the midnight line.
- Borders use Natural Earth's India point-of-view data. Some borders are disputed, and other countries show them differently.

## Contributing

Bug reports and ideas are welcome in [Issues](https://github.com/satyanarayana19/live-earth-wallpaper/issues). To change the code, fork the repository, make your change, check it with `--render`, and open a pull request.

## Licence and credits

The code is under the [MIT Licence](LICENSE).

- Earth and moon images: NASA. NASA does not endorse this project.
- Country borders: [Natural Earth](https://www.naturalearthdata.com/), public domain
- Weather data: [Open-Meteo.com](https://open-meteo.com/), CC BY 4.0. Its free service is for non-commercial use only.
