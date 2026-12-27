# Dusk guide

Everything Dusk does, in detail. For an overview and installation, see the [README](../README.md).

- [Settings](#settings)
- [Dimming below the minimum](#dimming-below-the-minimum)
- [Warmth](#warmth)
- [Automation](#automation)
- [App Rules](#app-rules)
- [Presets](#presets)
- [BlackOut, FaceLight and XDR](#blackout-facelight-and-xdr)
- [Shortcuts](#shortcuts)
- [Known limits](#known-limits)
- [For developers](#for-developers)

## Settings

Choose **Settings…** from Dusk's menu. Changes take effect immediately.

| Tab | What's there |
|---|---|
| General | Open at login, brightness keys, global shortcuts, Night Shift, True Tone, automatic dark appearance |
| Displays | Sliders for each display, BlackOut, FaceLight, XDR and below-minimum options |
| Warmth | The daily schedule, temperatures, wake time, location and color effects |
| Automation | Brightness modes, learning, the light sensor and the daily brightness schedule |
| App Rules | Pause warmth or set brightness for an app |
| Presets | Save and apply whole setups |
| Shortcuts | Record, change or clear key combinations |

**Automatic dark appearance** switches macOS to Dark Mode below 30 lux. It uses System Events and may ask for permission. Dusk remembers whether your Mac was light or dark when it started, but can't restore macOS's own automatic schedule.

## Dimming below the minimum

There are 16 steps below zero. The first 15 darken the picture and the last turns the backlight off. One press up always brings it back, and waking your Mac never leaves the screen off.

Above zero, Dusk passes each brightness press on to macOS. Volume keys always go straight to macOS.

Dusk dims by scaling each display's calibrated color table toward black, together with warmth. If the table is unavailable, or f.lux is running, it uses a dark overlay instead. To always use the overlay, turn on **Settings → Displays → Use a dark overlay**. **Enhance contrast** makes dimmed content easier to read.

## Warmth

Set Daytime, Evening and Bedtime separately in **Settings → Warmth**, from 1200 to 6500 K. The graph shows the whole day, midnight to midnight. **Preview** plays it on your displays in 12 seconds. Stop it or close the window to end early. The slider in the menu changes whichever part of the day it is now.

Bedtime color arrives nine hours before your wake time. For sunrise and sunset, choose **Use My Location** for a single macOS location request, or **Set Manually…** to enter coordinates. Location mode uses the same place.

- **Pause Warmth** returns to neutral color for an hour or until sunrise. Resume early from the menu.
- **Pause in full-screen apps** checks whether the front window covers a whole screen, so borderless windows can count too.
- **Dim when warmth is paused or off** darkens the picture by 35% to soften the change.
- **Movie Mode** uses a 4500 K tint that fades out in the shadows, for 2½ hours.
- **Darkroom** inverts brightness and shows it in red.

Choose an effect again to return to the schedule. Movie Mode and Darkroom keep running in full screen, but apps you've excluded still pause them.

## Automation

Dusk starts in **Manual**, which changes nothing on its own.

| Mode | How it works |
|---|---|
| Sync | Other displays follow the one you choose, including contrast where supported. If you adjust a follower by hand, it holds for a second. |
| Sensor | Reads the built-in light sensor once a second and averages up to 15 readings. **Set Brightness Here…** adds a point to the starting curve of seven. You can also hold monitor contrast at 20%. |
| Location | Follows the height of the sun, from −20% at night to 100% when it's as high as it gets all year at your latitude. |
| Clock | Follows times you add, each with a brightness and optional contrast. Ramp over 0, 5 or 30 minutes, then hold until the next entry or for 30, 60, 120 or 240 minutes. After a timed hold, Dusk returns to your last manual setting. |

**Learn my brightness adjustments** is off by default. In Sensor and Location modes, or on a display following another in Sync, change the brightness with Dusk's slider, shortcuts or brightness keys. Each display learns its own curve for each mode. Turning the screen off, automatic changes and changes made under an app rule don't count. **Reset Learned Brightness** clears the curves.

## App Rules

A rule applies while its app is in front. Search for an app, then:

- Turn on **Pause warmth** to see true color in that app.
- Choose **Fixed…** for a set brightness from 0 to 100.
- Choose **Offset…** to go up or down from the current level by up to 100.

Leave contrast blank to keep it as it is.

## Presets

**Save Current Settings…** stores the brightness, contrast, volume and warmth of every connected display under a name. Applying a preset pauses brightness automation. Choose **Restore** in Settings, or **Resume Previous Settings** in the menu, to go back.

Presets don't include temporary effects such as BlackOut, FaceLight and XDR. A screen that's off is saved at its lowest lit step.

## BlackOut, FaceLight and XDR

**BlackOut** turns a display off without putting your Mac to sleep. To get it back, click the dark screen or press a brightness key. If Dusk has Accessibility access, you can also tap Command eight times quickly. In **Settings → Displays**, you can have the built-in display go dark whenever a separate external display connects, and dim the keyboard along with it.

**FaceLight** sets full brightness and covers the screen in warm white. On monitors that support it, contrast goes to 90%.

**XDR Boost** is experimental and appears only on displays that report extended range. It raises brightness, turns Night Shift off while it runs, and waits up to eight seconds for the display to respond. **Boost limit** sets how much of the extra range to use. With **Double-tap brightness up to boost**, press the key twice at maximum. This needs **Use brightness keys**. Turning the boost off restores your previous brightness.

## Shortcuts

Click a shortcut in **Settings → Shortcuts** and press the new keys. Include Command, Option or Control. Escape cancels. **Restore Defaults** resets them all.

| Keys | Action |
|---|---|
| Brightness keys | One step |
| ⌥⇧ + brightness keys | A quarter step |
| ⌘F1 / ⌘F2 | Darker / brighter |
| ⌥⌘F1 / ⌥⌘F2 | Darker / brighter by a quarter step |
| ⌃⌘0 to ⌃⌘4 | 0, 25, 50, 75, 100% |
| ⌃⌘5 | FaceLight |
| ⌃⌘6 | BlackOut |
| ⌃⌘7 / ⌃⌘8 | Night Shift / True Tone |
| ⌘F11 / ⌘F12 | Monitor volume down / up |
| ⇧⌘F1 / ⇧⌘F2 | Monitor contrast down / up |

The last two rows work only when a monitor with those controls is connected. Movie Mode, Darkroom, pausing warmth and your presets have no keys until you add them.

## Known limits

- Dusk has only been tested on one MacBook Air (M5) with macOS 27.3.
- External monitor control over DDC hasn't been tried on a real monitor. Neither have Sync and Auto BlackOut, which need one.
- XDR Boost still needs testing for how much brighter it looks and how it behaves with HDR video.
- Until you set a location, or Dusk imports one from f.lux, it assumes sunrise at 7:00 AM and sunset at 6:00 PM.
- Warmth waits while f.lux is open, because two apps can't share the color table.
- Whether the pointer dims with the picture depends on how macOS draws it.
- Coming up from below zero, Dusk's pop-up stays until it fades. The next press shows macOS's own again.
- Dusk relies on private macOS interfaces, so a macOS update can break parts of it.

## For developers

`./build.sh` builds `build/Dusk.app` with `swiftc`. It signs with your own certificate if you have one, so macOS remembers Dusk's permissions between builds.

| File | Job |
|---|---|
| `App.swift` | Menu, menu bar icon and brightness pop-up |
| `SettingsWindow.swift` | The Settings window |
| `SettingsLink.swift` | Runs that window as its own process, so closing it frees its memory, and carries changes between the two |
| `Display.swift` | Backlight, dimming, color table, BlackOut, FaceLight and XDR |
| `Warmth.swift`, `WarmthPanel.swift` | Sun times, schedule, graph, effects and exceptions |
| `Automation.swift`, `LightMenu.swift` | Brightness modes, app rules and their menu |
| `Presets.swift`, `Shortcuts.swift` | Learned curves, presets and shortcut editor |
| `Effects.swift` | Contrast and extended-range layers, keyboard light, recovery gesture |
| `Input.swift` | Brightness keys and global shortcuts |
| `DDC.swift` | External monitors |
| `Check.swift` | Hardware self-test |

### Tests

| Command | What it does |
|---|---|
| `Tests/run.sh` | Offline checks. Leaves your display alone. |
| `build/ColourTests --offscreen --sensor` | Also builds hidden layers and reads the light sensor. Add `--preview` to run the full preview without a display attached. |
| `build/ColourTests --gamma` | Briefly applies and restores a 1% dim and slight tint on a neutral main display. |
| `build/Dusk.app/Contents/MacOS/Dusk --check` | Tests the real hardware, then puts everything back. The screen flickers and goes dark briefly. Add `--bright` to include FaceLight. |

The icon is built from [Dusk.icon](../design/Dusk.icon) with Icon Composer tooling, and older versions of Xcode use the bundled ICNS. See the [icon notes](../design/README.md).
