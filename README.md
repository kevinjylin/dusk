<img src="docs/icon.png" width="96" alt="">

# Dusk

A small, free menu bar app for all of your Mac screen's light: brightness, dimming below the normal minimum, and warmer colours in the evening. It covers the everyday parts of what [Lunar](https://lunar.fyi) and [f.lux](https://justgetflux.com) do, with no account, no limits and no network access.

Dusk is an independent project. It is not affiliated with Lunar or f.lux and contains no code from either.

<img src="docs/menu.png" width="330" alt="Dusk's menu, with a brightness slider and a warmth slider">

## What it does

- **Sub-zero dimming.** Keep pressing the brightness key past the minimum and the picture keeps getting darker. The last step switches the backlight off, and one press brings it back.
- **The same pop-up as macOS**, with the same glass and motion, until you go below zero, when the sun becomes a moon.
- **Warmth.** Follows sunrise and sunset, then gets warmer before bed.
- **BlackOut and FaceLight.** Turn the screen off without sleeping, or use it as a light.
- **Night Shift and True Tone** switches.
- **External monitors** over DDC: brightness, contrast and volume. *Written, but not yet tried on a real monitor.*

It uses about 20 to 30 MB of memory and practically no CPU when idle.

## Install

You need an Apple Silicon Mac and Xcode. There is no ready-made download yet.

```sh
git clone https://github.com/kevinjylin/dusk.git
cd dusk
./build.sh
cp -R build/Dusk.app /Applications/
open /Applications/Dusk.app
```

Then choose **Options → Dusk Handles Brightness Keys** in the menu and allow Dusk under Accessibility. Without that, use the slider or the shortcuts.

macOS uses one pop-up for both brightness and volume, so Dusk also handles the volume keys for the Mac's own speakers. Headphones and other outputs stay with macOS. To leave volume alone, turn off **Options → Show Volume in the Same Pop-Up**.

Dusk and f.lux cannot both control colour, so Dusk's warmth waits while f.lux is open.

## Shortcuts

| Keys | Action |
|---|---|
| Brightness keys | One step (add ⌥⇧ for a quarter step) |
| ⌘F1 / ⌘F2 | Darker / brighter |
| ⌃⌘0 to ⌃⌘4 | 0, 25, 50, 75, 100% |
| ⌃⌘5 | FaceLight |
| ⌃⌘6 | BlackOut |
| ⌃⌘7 / ⌃⌘8 | Night Shift / True Tone |

Volume (⌘F11, ⌘F12) and contrast (⇧⌘F1, ⇧⌘F2) appear when a DDC monitor is connected.

## Known limits

- Only tested on one MacBook Air (M5) with macOS 27.3.
- There is no way to set your location in the app yet. Dusk copies it from f.lux on first launch if f.lux has been set up. Otherwise it assumes sunrise at 7:00 and sunset at 18:00.
- Sub-zero dimming is a dark layer over the screen, so the pointer stays bright until the last step.
- It relies on private macOS interfaces, so a macOS update can break parts of it.

## How it works

| File | Job |
|---|---|
| `Display.swift` | Backlight, dimming layer, colour table, BlackOut, FaceLight |
| `Warmth.swift` | Sun times, evening schedule, colour temperature |
| `DDC.swift` | Talks to external monitors |
| `Input.swift` | Brightness keys and global shortcuts |
| `App.swift` | Menu, icon and the brightness pop-up |
| `Check.swift` | `Dusk --check` tests the real hardware, then puts everything back. The screen flickers and goes dark briefly. Add `--bright` to include FaceLight. |

The icon was one of four concepts generated with GPT-6.3 Astra. The others are in [`design/`](design/).
