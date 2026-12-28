<p align="center">
  <img src="docs/icon.png" width="128" alt="Dusk app icon, a silver disc with a graphite crescent">
</p>

<h1 align="center">Dusk</h1>

<p align="center">
  <strong>Your Mac's screen, just right at any hour.</strong><br>
  Dimmer than the minimum. Warmer after sunset. Free and open source.
</p>

<p align="center">
  <a href="#install">Install</a> &nbsp;·&nbsp;
  <a href="#shortcuts">Shortcuts</a> &nbsp;·&nbsp;
  <a href="docs/guide.md">Guide</a>
</p>

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" alt="Dusk's settings window with the day's warmth schedule, beside its menu bar menu">
</picture>
</p>

Dusk is a small, open source menu bar app that takes care of your screen's light. It has the brightness features [Lunar](https://lunar.fyi) sells as Pro and the evening warmth people use [f.lux](https://justgetflux.com) for, in one place, built to look and act like part of macOS.

No account. No subscription. No daily limit. It never goes online.

## Darker than the minimum

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/popup-dark.png">
  <img src="docs/popup-light.png" width="407" alt="The brightness pop-up below zero, showing a moon and a partly filled bar">
</picture>
</p>

macOS stops at its lowest brightness. In a dark room, that's still bright.

With Dusk, keep pressing the same key. The sun turns into a moon and the screen keeps getting darker, one step at a time. The last step turns the backlight off, and one press brings it back.

## Warmer as the night goes on

- **Follows the sun.** Color warms at sunset, then again before bed. You set how warm, from 6500 K down to 1200 K.
- **See the whole day in 12 seconds.** Press Preview and watch your schedule play on the screen.
- **Steps aside when color matters.** Pause for an hour, until sunrise, in full screen, or whenever a certain app is in front.
- **Movie Mode and Darkroom.** One keeps shadows natural while you watch. The other turns everything red on black.

Coming from f.lux? Dusk picks up your temperatures, wake time and location the first time it opens.

## Brightness that sets itself

| Mode | What your screen follows |
|---|---|
| **Sensor** | The light in the room |
| **Location** | The height of the sun where you are |
| **Clock** | A schedule you write |
| **Sync** † | Another display, usually your MacBook's |

Turn on learning and Dusk remembers your corrections, separately for each display. **App Rules** set the brightness for a particular app. **Presets** save a whole setup and bring it back in one click.

## One click away

- **BlackOut** turns the screen off while your Mac keeps working. Click to bring it back.
- **FaceLight** turns the screen into a soft, warm light for video calls.
- **XDR Boost** goes past normal maximum brightness on displays with the headroom. *Experimental.*
- **Night Shift and True Tone** sit in the same menu, each with its own shortcut.
- **External monitors** † get brightness, contrast and volume sliders too.

## What it costs elsewhere

| In Dusk, free | Elsewhere |
|---|---|
| Sync †, Sensor, Location and Clock modes | Lunar Pro |
| BlackOut and Auto BlackOut † | Lunar Pro |
| FaceLight | Lunar Pro |
| Per-app brightness | Lunar Pro |
| XDR brightness (experimental) | Lunar Pro |
| Unlimited brightness changes | Lunar Pro. Free Lunar stops at 100 a day |
| Dimming below the minimum | Lunar, free |
| Sunset schedule, Movie Mode, Darkroom | f.lux, free for personal use |

Lunar Pro was $23 in December 2026. It still does more for a desk full of monitors, including input switching, network control, a command line and Apple Shortcuts.

† Built, but not yet tried on a real external monitor. If you have one, [tell me how it goes](https://github.com/kevinjylin/dusk/issues).

## Part of the Mac

- **macOS's own pop-up.** Above zero, macOS draws it. Dusk's matching one appears only where macOS stops.
- **Standard controls.** A real menu, a real Settings window, system symbols, light and dark.
- **Out of the way.** 2 MB on disk and 0% CPU when idle. No Dock icon.
- **Private.** Your location, schedule and settings stay on your Mac. Sunrise and sunset are worked out there too.

## Install

You need a Mac with Apple silicon, macOS 14 or later, and [Xcode](https://apps.apple.com/app/xcode/id497799835). There's no ready-made download yet, but the build takes a few seconds.

```sh
git clone https://github.com/kevinjylin/dusk.git
cd dusk
./build.sh
cp -R build/Dusk.app /Applications/
open /Applications/Dusk.app
```

Then let Dusk use your brightness keys:

1. Click the sun in the menu bar and choose **Settings…**
2. Under **General**, turn on **Use brightness keys**.
3. Allow Dusk under **Accessibility** when macOS asks.

Without that, the slider and shortcuts still work. If f.lux is open, choose **Switch From f.lux to Dusk** in the menu, since only one app can control color at a time.

## Shortcuts

| Keys | Action |
|---|---|
| Brightness keys | One step darker or brighter |
| ⌥⇧ + brightness keys | A quarter step |
| ⌘F1 / ⌘F2 | Darker / brighter |
| ⌃⌘0 to ⌃⌘4 | 0, 25, 50, 75, 100% |
| ⌃⌘5 | FaceLight |
| ⌃⌘6 | BlackOut |
| ⌃⌘7 | Night Shift |
| ⌃⌘8 | True Tone |

Change any of them in **Settings → Shortcuts**, where you can also add keys for Movie Mode, Darkroom, pausing warmth and your own presets.

## Before you rely on it

Dusk is young. So far it has run on one Mac, a MacBook Air (M5) with macOS 27.3. It uses private macOS interfaces to reach the backlight, so a macOS update can break parts of it. The [guide](docs/guide.md#known-limits) lists every known limit.

---

<p align="center">
  <sub>Open source under the <a href="LICENSE">MIT License</a>.</sub><br>
  <sub>Dusk is an independent project. It isn't affiliated with Lunar or f.lux and contains no code from either.</sub>
</p>
