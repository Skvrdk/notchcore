# How Notchcore works

Swift 5 mode, SwiftUI for the island and the settings, Metal and Core Animation for everything that moves with the sound. No packages: `build.sh` compiles all of `Sources/` with one `swiftc` call.

## The path of the sound

```
Core Audio tap ── LiveWave ──┬── bands and beats ──────────> Island ──> all views
                             └── SoundMeters ── Course ──┐
                                 measurements, hardness  ├──> Metal views read them every frame
                                 Recall: levels of       │
                                 earlier listenings ─────┘
```

1. `LiveWave` opens a private tap on the system's output. It holds the sound back by the delay the output device reports, so that pictures match wireless headphones, and reopens a tap that has gone silent.
2. `BandMeter` and `BeatMeter` turn it into four bands and beats. `BeatMeter` can also foresee a beat by a few hundredths of a second.
3. `SoundMeters` measures everything the strip shows, plus the *hardness* from 0 to 1. It is written on the audio queue and read by the views, always under `lock`.
4. `Course` follows the shape of a track: play, rest, run-up, held breath, drop. `Recall` adds the drops known from earlier listenings.
5. `Island` holds the shared state (track, cover, alerts, heat) and passes kicks on to the views. `Dye` gives every effect the same cover colours at the same moment.

The current track comes another way. macOS answers only its own programs about it, so `NowPlaying` starts `/usr/bin/perl`, which loads `nowplaying.dylib` (from `nowplaying.m`). The helper prints one JSON line per change and reads commands from its standard input.

## Windows

`AppDelegate` in `main.swift` owns one transparent panel per layer. Clicks pass through all of them except the open island and the drops, which can be grabbed and thrown.

| From top to bottom | View |
| --- | --- |
| Above the menu bar | `IslandView` with `MetersView` and `NotchFlight` |
| Just under the island | `EdgeGlow` |
| Under the menu bar and the Dock | `ScreenFrame` |
| Over ordinary windows | `Drop` (all toys), `WindowWave` |
| Over the desktop picture, under the icons | `Wallpaper`, and above it the seismograph |

## Files

| Area | Files |
| --- | --- |
| App, windows, self-test | `main.swift` |
| Texts in English and Russian | `Resources`, `strings.py` |
| Island | `IslandView`, `Settings`, `Preview`, `Welcome` (first launch), `MenuBar` (free space in the menu bar), `FullScreen` |
| System | `System` (track, battery, sound output), `MediaKeys` (volume, brightness), `Calendar`, `Weather`, `Lyrics`, `LockScreen` |
| Sound | `LiveWave`, `SoundMeters`, `Course`, `Recall` |
| Strip and frame | `MetersView`, `ScreenFrame`, `NotchFlight` |
| Edge light | `EdgeGlow`, `EdgeFire`, `EdgeLooks` |
| Wallpaper | `Wallpaper`, `Beam` (stereo figures), `Shapes` and `Sketch` (line figures, plucking), `Formula` and `Plot`, `Seal` (pentagram), `Lens` (hyperspeed), `Chant` (its lyrics), `Glass` (glow) |
| Windows' toys | `Overlay` (what they share), `Toys`, `Drop` |
| Colour | `Dye` |

`icon.swift` draws `AppIcon.icns` and is not part of the app.

## Private parts of macOS

| Framework | Used for |
| --- | --- |
| MediaRemote | Current track and player commands, in the helper |
| DisplayServices | Brightness |
| SkyLight | Full-screen spaces, windows' corners, lock screen |

They are looked up by name while the app runs, so check them first after a macOS update.

## Settings

Every setting is a UserDefaults key listed in `defaultSettings` in `Settings.swift`. Views use `@AppStorage`; other code calls `setting("key")` or `number("key")`. `AppDelegate.applySettings` runs after each change and opens or closes the windows. `SettingsView.Place` lists the pages of the settings window.

`Preview` shows the effects above the settings. `Resources/Previews` has a silent 640×360 film for each, named like the setting (`toy.sand.mp4`, `frame.wave.mp4`); the self-test fails when one is missing. The figures of the line are drawn live. Films that flicker belong in `Preview.flickers`: they wait for a click.

## Self-test

`Notchcore.app/Contents/MacOS/Notchcore --self-test` runs the checks in `main.swift` without opening a window. `build.sh` runs it after each build. New logic gets a check there. The names in it share one scope, so they must not repeat.

## Releases

Raise `VERSION` in `build.sh`, run `./installer.sh` and attach `Notchcore-<version>.pkg` to a GitHub release with the tag `v<version>`. Build releases on the Mac that has the `Notchcore Local Signing` certificate: with the same signature people keep their Accessibility permission after an update. The installer that GitHub Actions builds after each push is signed ad hoc and is only for checking.

## Languages

The Russian texts in `Sources` are the keys, and `Resources/en.lproj/Localizable.strings` has the English ones. SwiftUI looks up a literal in `Text`, `Toggle` or `Section` by itself; a text that is a `String` needs `String(localized:)`. `build.sh` runs `strings.py`, which stops the build when a text has no translation. For another language, copy `en.lproj` and add its name to `LanguagePicker`.

## Adding things

**A toy.** Add a case to `Toy` in `Toys.swift` with its title, list it in `allCases`, and draw it in `Stage` next to the other cases.

**A look of the edge light or the frame.** Add a case to `EdgeLook` or `FrameLook` with its title, then its branch in the shader. The shader knows looks by their order, so add new ones at the end.

**A line figure.** Add its name to `Shapes.all` (a stroke at a drop) or `Shapes.calms` (calm tracks), then its points. The settings list it by themselves.

**A formula with a graph.** Add its steps to `Formula.courses`, written like TeX, and a case with the same number to `Plot`.

## Pitfalls

- Never read `island.heat`, `jolt`, `peak` and the like inside `meters.lock.withLock`: they take the same lock.
- Do not stop the tap on the queue that receives the sound: it waits for itself for good.
- `NSScreen.visibleFrame` is slow. Do not ask for it every frame.
- Feed sound code silence, a constant, NaN and infinity, not only music.
- Keep the names `local.notchcore` and `Notchcore Local Signing`: settings, permissions and track memory depend on them.
- `shortcut:` comments mark known limits and say when to lift them.
