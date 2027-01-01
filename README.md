<p align="center"><img src="docs/images/icon.png" width="128" alt="Notchcore icon"></p>

# Notchcore

[Русская версия](README.ru.md)

Notchcore turns the notch of a MacBook into a player, a set of indicators and a rough, oscilloscope-style music visualizer. It is a native macOS app in Swift and Metal, with no third-party dependencies.

> [!WARNING]
> **Photosensitivity.** The hardness effects (lightning, noise, hyperspeed) flicker and move fast. They are **on by default**, except on a Mac with *Dim flashing lights* or *Reduce motion* turned on. If you or somebody near the screen is sensitive to flashing light, turn them off in the last step of the first launch, or later in Settings → Hard tracks.

![Hyperspeed on a hard track](docs/images/hyperspeed.jpg)

<details>
<summary>Show it in motion (flickers)</summary>

![Lightning strikes the windows](docs/images/bolts.gif)

![The pentagram appears at 100 %](docs/images/pentagram.gif)

![Flight through hyperspeed](docs/images/hyperspeed.gif)

</details>

## What it does

**In the notch**

- The current track of any player that reports to macOS: cover, seeking, next and previous, shuffle and repeat, choice of the sound output. It opens when you point at it or click it.
- Its own volume and brightness indicators instead of the system ones.
- Alerts for charging, low battery and a new sound output.
- Upcoming calendar events and the weather.
- On a screen without a notch it shows a small capsule instead.
- The screen stays on while music plays. You can turn this off in Settings → Music.

![The open player with meters on both sides](docs/images/player.gif)

![Volume, brightness and charging shown in the notch](docs/images/hud.gif)

**For music** (each part has its own switch; most are on from the start)

- **Strip of meters** in the free part of the menu bar: spectrogram, waveform, loudness, stereo, VU, oscilloscope, spectrum. It never covers menus or status icons.
- **Frame** around the screen in the same style, in six looks.
- **Live wallpaper**: a wave on an oscilloscope grid, or stereo figures, with synced lyrics below. Formulas that rewrite themselves on the beat appear beside it, each with its own graph.
- **Toys on windows**: sand, strings, cubes, lightning, drops, a seismograph and others. They hold on to the edges of real windows and let clicks through.
- **Hardness effects**: Notchcore measures how dense and distorted the sound is. The harder the track, the wilder the colours; at 100 % a pentagram appears and the space folds into hyperspeed. The words of the song fly along, each when it is sung if the database knows the time, and the drop smashes the line that gathered before it.
- **Edge light** around the screen and the notch: smooth light, fire, waves, a comet and more.

The settings show a short preview of each effect. Those that flicker play only after a click.

![Cubes, a target lock, the frame and the wave around two windows](docs/images/toys.gif)

![Formulas and graphs beside the wave](docs/images/formulas.gif)

![The next track: the screen collapses into a point and the colours of the new cover come in](docs/images/next.gif)

![The wave around the edges of windows](docs/images/wave.gif)

<table>
<tr>
<td width="50%"><img src="docs/images/frames.gif" alt="Frame: five of its six looks, here in a corner of the screen"><br>Frame: five of its six looks, here in a corner of the screen</td>
<td width="50%"><img src="docs/images/glow.gif" alt="Edge light: waves, fire, a comet, sparks, an equalizer"><br>Edge light: waves, fire, a comet, sparks, an equalizer</td>
</tr>
<tr>
<td colspan="2" align="center"><img src="docs/images/figures.gif" width="50%" alt="Wallpaper: a figure drawn by the stereo sound"><br>Wallpaper: a figure drawn by the stereo sound</td>
</tr>
</table>

**Every toy**

<table>
<tr>
<td width="50%"><img src="docs/images/sand.gif" alt="Sand"><br>Sand</td>
<td width="50%"><img src="docs/images/strings.gif" alt="Strings, which the cursor can pluck"><br>Strings, which the cursor can pluck</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/cubes.gif" alt="Cubes hold on while the window moves"><br>Cubes hold on while the window moves</td>
<td width="50%"><img src="docs/images/bars.gif" alt="Equalizer"><br>Equalizer</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/drops.gif" alt="Drops with faces"><br>Drops with faces</td>
<td width="50%"><img src="docs/images/figure.gif" alt="Walking figure"><br>Walking figure</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/spikes.gif" alt="Spikes"><br>Spikes</td>
<td width="50%"><img src="docs/images/sight.gif" alt="Target lock"><br>Target lock</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/seismograph.gif" alt="Seismograph under the windows"><br>Seismograph under the windows</td>
</tr>
</table>

The pictures come from the app's own drawing code, fed with a test track and test covers. The windows in them are made up.

## Requirements

- macOS 15 or later. Developed and tested on an Apple silicon MacBook Air with macOS 26; Intel Macs are untested.

The interface is in English and Russian. It follows the language of the Mac; to choose another one, open Settings → General.

## Install

For Macs with Apple silicon:

1. Download `Notchcore-….pkg` from [Releases](https://github.com/Skvrdk/notchcore/releases/latest) and open it.
2. The installer is not signed with a paid Apple certificate, so macOS refuses to open it the first time. If you trust it, go to System Settings → Privacy & Security, scroll down and press **Open Anyway**.
3. Follow the installer and open Notchcore from Applications.

Three short steps let you choose what to switch on and tell what flickers and what leaves your Mac; nothing starts until you press **Start**.

There is no menu bar icon. To reach the settings, open the app once more or press the gear in the open player.

To update, quit Notchcore in its settings and run the new installer. Settings and permissions stay.

## Build it yourself

1. Install the Xcode Command Line Tools:

```bash
xcode-select --install
```

2. Download or clone this repository, open its folder in Terminal and build the app. The script ends with a self-test and prints `ok`:

```bash
./build.sh
```

3. Move `Notchcore.app` to the Applications folder and open it.

### Keep the permissions between builds

macOS ties the Accessibility permission to the app's signature. Without a certificate the script signs the app ad hoc, and you have to grant the permission again after every build. To avoid that, create a certificate once:

1. Open Keychain Access → Certificate Assistant → Create a Certificate.
2. Name it `Notchcore Local Signing`, choose Self-Signed Root and the type Code Signing.
3. Run `./build.sh` again. It finds the certificate by its name.

## Permissions

All of them are optional; without one, only the matching part stays off.

| Permission | What for | When macOS asks |
| --- | --- | --- |
| Accessibility | Volume and brightness keys, so that the system indicators stay hidden. Ordinary typing never reaches the app. | When you press **Start** at the first launch |
| System audio recording | Everything that moves with the sound | At the same moment, because the music effects are on by default |
| Calendars | Upcoming events | When you turn the calendar on |

## Privacy

No accounts, no analytics. Notchcore uses the network in two cases:

- **Lyrics**, while the live wallpaper and **Show lyrics** are on (they are by default): the title and the artist go to [lrclib.net](https://lrclib.net). This works with any player. Music in a browser is included only if you turn on **Lyrics for music in a browser too**, because the titles of the videos you watch are then sent too.
- **Weather**, once you enter a city: its name, then its coordinates go to [Open-Meteo](https://open-meteo.com). Location services are not used.

Sound is measured in memory and never recorded. While the wallpaper and the hardness effects are on, the *track memory* keeps levels only (bass, middle, treble and hardness, 20 times a second) so that drops are known the next time. It holds at most 1000 tracks on your Mac, under hashed names, and you can clear or turn it off in the settings.

## Troubleshooting

| Problem | What to do |
| --- | --- |
| The system volume indicator is back | System Settings → Privacy & Security → Accessibility: remove Notchcore and add it again. Typical after an ad hoc build. |
| The meters are flat while music plays | Allow Notchcore under Screen & System Audio Recording and restart it. |
| The picture runs ahead of the sound or lags | Settings → Music → **Picture after sound**. The delay that headphones report is already taken into account. |
| No lyrics | Not every song is in the database, and a version of another length does not count: the words would come at the wrong time. The title is shown instead. For music in a browser, turn on **Lyrics for music in a browser too**. |

## Uninstall

Turn off **Open at login** in the settings, quit Notchcore in Activity Monitor and delete it from Applications. Settings and track memory remain; these commands delete them for good:

```bash
defaults delete local.notchcore
```

```bash
rm -r ~/Library/"Application Support"/Notchcore
```

## Known limits

- Notchcore uses private macOS frameworks for the current track, brightness, full-screen detection and the lock screen. It cannot be in the App Store, and a macOS update may break these parts.
- The lock screen widgets are experimental. Anyone who looks at the locked screen sees them.

## For developers

How it is built inside, and how to add a toy, a look or a figure: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Licence

[MIT](LICENSE).

Inspired by [Alcove](https://tryalcove.com). Notchcore is an independent project with its own code and design, not affiliated with Alcove, Apple or Spotify.
