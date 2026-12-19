# Shark Config

[![Release](https://img.shields.io/github/v/release/flaviotoribio/shark-config-mac)](https://github.com/flaviotoribio/shark-config-mac/releases/latest)
[![Tests](https://github.com/flaviotoribio/shark-config-mac/actions/workflows/test.yml/badge.svg)](https://github.com/flaviotoribio/shark-config-mac/actions/workflows/test.yml)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)](#install)
[![License: MIT](https://img.shields.io/github/license/flaviotoribio/shark-config-mac)](LICENSE)

A native macOS app and command-line tool for the settings of Attack Shark mice: the R1 it was written for, and 17 other models that share its protocol (X1, X3, X6, X8, X11, G3 and V3 series, V5 SE, V6). Everything it changes is stored in the mouse, so the app does not need to stay open.

This is an independent project, not affiliated with Attack Shark.

<img src="Support/Screenshots/demo.webp" width="903" alt="A tour of the app: Overview, DPI, Buttons with the function menu and the macro editor, Lighting, Power &amp; Sensor, Device Info and Raw Data">

## Install

Download `Shark-Config-<version>.zip` from the [releases page](https://github.com/flaviotoribio/shark-config-mac/releases), unzip it and move Shark Config to Applications. It runs on macOS 14 or later, on Apple silicon and Intel Macs.

The app is not signed with an Apple developer certificate, so macOS blocks it the first time. Open it once, dismiss the warning, then go to System Settings → Privacy & Security and click Open Anyway. This is needed only once per version.

## Features

- Battery level and charging state
- DPI stages: number of stages, value and color of each
- Polling rate
- Ripple control, angle snapping, motion sync and lift-off distance
- Sleep timers and key response time
- Lighting mode, color, brightness and speed (R1, X6 and X11, the models with a lighting effect)
- On-board profiles
- Button assignment: mouse, DPI, media and profile functions, keyboard shortcuts, macros
- Macros the mouse plays by itself: keys, mouse buttons, waits and (on some models) pointer moves
- Backup to a file and restore, covering every profile and stored macro
- Factory defaults for one profile or the whole mouse
- Reconnect (⌘K): detaches and attaches the mouse or dongle again, which clears stuck or late clicks without touching the cable
- Game Mode (⌘G): turns macOS pointer acceleration off for every mouse
- Device info for diagnostics: model, firmware, USB IDs and registry path of the mouse and dongle, copyable as text
- Raw data: the settings reports exactly as the mouse sent them
- Debug log (Help → Debug Logging, then Save Debug Log As…): the device details and every report exchanged with the mouse, for reporting how a model behaves
- Works by USB cable, through the 2.4G dongle and over Bluetooth (with fewer settings there)

## Supported mice

| Model | Max DPI | Polling | Ripple control | Angle snapping | Button assignment | Macros | Other sensor options |
| --- | --- | --- | --- | --- | --- | --- | --- |
| R1 | 18000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | |
| X11 | 22000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | |
| X11 Pro | 24000 | to 1000 Hz, plus a receiver rate | ✓ | ✓ | ✓ | ✓ | |
| X11 SE, V5 SE | 24000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | |
| X8 SE, G3, G3 Pro, V3, V3 Pro, V6 | 25000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | |
| X3, X6 | 26000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | motion sync |
| X3 Pro | 26000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | motion sync, lift-off distance |
| X1, X8 Plus | 40000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | motion sync, lift-off distance |
| X8 Pro | 40000 | to 1000 Hz, plus a receiver rate | ✓ | ✓ | ✓ | ✓ | motion sync, lift-off distance |
| X3 Max | 42000 | to 1000 Hz | ✓ | ✓ | ✓ | ✓ | motion sync, lift-off distance |

Only the R1 has been fully tested on a real mouse, by cable and through the dongle. An X3 that identifies itself as an R1 was read and had one setting changed. The other models are checked against reference values in the unit tests only, so feedback on them is welcome.

The app reads whatever the mouse returns and works without the rest:

- Settings the mouse does not return are shown as the model's factory defaults, with a warning, followed by the changes made since it was connected. Changing one of them sends its whole group (for example every DPI stage), since the app cannot know what the mouse held.
- A change is confirmed by reading it back, or by the mouse's own reply where it cannot be read back. If neither arrives, the app says so.
- Models other than the R1 do not report their button assignments (the V3, V3 Pro and V6 do, when they answer), nor most of their macros.
- Each model offers the buttons its hardware lets you reassign.

Some X3 and X6 units identify themselves as an R1. The app shows them as X3 and X6, and Device Info notes the variant. The app tells them apart by the buttons each model keeps in slots that cannot be reassigned, or else by their version report; when neither settles it, it asks which one the mouse is (`--model` in `sharkctl`). They work like the current X3 and X6, and this X3 adds lift-off distance (1 or 2 mm). Some of these units ignore a change unless a profiles report comes right before it, so the app first sends the mouse its own profiles back. One such X3 (firmware 1.10) was read by cable and through the dongle, and its DPI stage was switched; nothing else was tried on it, and the X6 is untested.

Limits:

- Through the dongle the mouse stops answering while it sleeps: move it and try again.
- Over Bluetooth the app reads the profile in use and sets DPI, sensor options, buttons, lighting and power timers. The polling rate, profiles, macros, resets, restoring a backup and Reconnect need the cable or the dongle. Only a mouse already connected to this Mac is used; the app never scans for others. `sharkctl` does not use Bluetooth. Tested on the R1 only.
- The X3 Pro works through its standard dongle only, not by cable, so its rates above 1000 Hz are not available.
- The high-speed (4K/8K) receivers of the X3 Pro, X8 Pro and X11 Pro are not supported, nor are firmware updates.

## Command-line tool

`sharkctl` reads and changes the same settings from a terminal. It comes inside the app, at `/Applications/Shark Config.app/Contents/MacOS/sharkctl`, and as a separate `sharkctl-<version>.zip` on the releases page. Run `sharkctl help` for the commands. Don't run it while the app is open on the same mouse.

## Building

Needs Xcode on macOS 14 or later. No other dependencies. The build is universal: it runs on Apple silicon and Intel Macs (tested on Apple silicon only).

```bash
make [run|demo|simulate|test|install|release|icon|clean]
```

Plain `make` builds `build/Shark Config.app` and `build/sharkctl`. `make demo` opens the app with sample data, no mouse needed. `make simulate` opens it with a simulated mouse that misbehaves in a chosen way (no answers, no confirmations, unknown model and so on, picked in the Simulate menu), to see how the window copes; real mice are left alone. The first time the app runs, macOS may ask for Input Monitoring permission.

To release: set the version in `Sources/SharkKit/Version.swift`, commit, then push a tag with the same number (`v0.1.0`). GitHub builds and publishes the zips. `make release` builds the same files locally into `build/release`.

## License

[MIT](LICENSE)
