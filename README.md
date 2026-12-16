<p align="center">
  <img src="AppIcon.png" width="128" alt="MacSys Status icon">
</p>

<h1 align="center">MacSys Status</h1>

<p align="center">
  A tiny desktop widget for macOS that shows what your Mac is doing right now.<br>
  No graphs, no charts, no clutter. Just four lines of numbers, updated every second.
</p>

<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-black">
  <img alt="Apple Silicon and Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-black">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-single%20file-orange">
</p>

---

## Demo

<p align="center">
  <img src="demo.gif" width="570" alt="MacSys Status updating live, with its right-click menu: background opacity presets, Float Above Windows, Open at Login, Quit and the author link">
</p>

<p align="center">
  <img src="screenshot.png" alt="MacSys Status widget on the desktop showing CPU, RAM, Wi-Fi and disk">
</p>

## What it shows

| Line | Meaning |
| --- | --- |
| **CPU** | How many of your cores are busy. "2.5 of 8 cores" means the equivalent of 2.5 cores running flat out, spread across all of them. |
| **RAM** | Memory in use out of the total installed, counted the same way as "Memory Used" in Activity Monitor. |
| **WI-FI** | Current download (↓) and upload (↑) speed on your Wi-Fi connection, in bytes per second. Shows "not connected" when Wi-Fi is off. |
| **DISK** | Free space on your startup disk out of its total size, counted the same way as Finder. |

## Features

- **Sits on your desktop like a widget.** It stays behind your app windows and appears on every Space.
- **Lightweight.** One small window, no Dock icon, no menu bar icon.
- **Drag it anywhere.** It remembers where you put it.
- **Adjustable background.** Pick from a solid frosted panel (100%) down to fully see-through text on your wallpaper (0%). Below 50% the text gets a soft outline so it stays readable.
- **Optional "Float Above Windows"** if you'd rather keep it on top of everything.
- **Open at Login** with one click.
- **Follows light and dark mode.**
- **Private.** It makes no network requests, collects nothing, and needs no special permissions (no Accessibility, Screen Recording or Location access).

## Install

1. Download the app: on this page click **Code → Download ZIP** and unzip it (or grab the zip from the Releases page, if there is one).
2. Move `MacSys Status.app` to your **Applications** folder.
3. Open it.

### "MacSys Status can't be opened"

The app is not signed with an Apple Developer ID, so macOS blocks it the first time you open a downloaded copy. To allow it, either:

- Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the MacSys Status message, or
- Run this once in Terminal:

  ```bash
  xattr -dr com.apple.quarantine "/Applications/MacSys Status.app"
  ```

If you'd rather not trust a prebuilt app, [build it yourself](#build-from-source) from the source in a few seconds.

## Using it

| To... | Do this |
| --- | --- |
| Move the widget | Drag it |
| Change the background transparency | Right-click → **Background Opacity** → pick 100%, 80%, 60%, 40%, 20% or 0% |
| Keep it above other windows | Right-click → **Float Above Windows** |
| Start it automatically when you log in | Right-click → **Open at Login** |
| Quit | Right-click → **Quit MacSys Status** |
| Visit the author's website | Right-click → **Made by Ljubomir Sinadinovski (sinadino.com)** |

Quit it and want it back? Open it again from Applications, Launchpad or Spotlight.

## How the numbers are measured

Everything is read directly from macOS, the same sources Activity Monitor and Finder use:

- **CPU:** per-core load from the kernel (`host_processor_info`), sampled every second. Each core's busy share is added up, so a fully loaded 8-core Mac reads "8.0 of 8 cores 100%".
- **RAM:** app memory + wired memory + compressed memory (`host_statistics64`), matching Activity Monitor's "Memory Used". Shown in binary gigabytes, like Activity Monitor.
- **Wi-Fi:** bytes received and sent on the Wi-Fi interface (found automatically, usually `en0`), measured over each second. Units are bytes (KB/s, MB/s), not bits.
- **Disk:** space available on the startup disk, including space macOS can free up on demand (purgeable), matching Finder. Shown in decimal gigabytes, like Finder. Refreshed every 15 seconds.

## Build from source

You need the Xcode Command Line Tools (the full Xcode app is not required):

```bash
xcode-select --install
```

Then, from this folder:

```bash
./build.sh
```

The script:

1. Compiles `main.swift` into a universal app (Apple Silicon + Intel).
2. Signs it locally (ad-hoc).
3. Quits the running copy, installs the new one to `/Applications/MacSys Status.app` and starts it.
4. Keeps a copy of `MacSys Status.app` in this folder.

The app icon is drawn by `make_icon.swift`. Delete `AppIcon.icns` and run `./build.sh` to redraw it.

For a quick check without the widget staying open, this prints the four lines, saves an image of the widget and quits:

```bash
"/Applications/MacSys Status.app/Contents/MacOS/MacSysStatus" --snapshot snapshot.png
```

## Project layout

```
MacSys Status.app  prebuilt app (refreshed by build.sh)
main.swift         the whole app: measurements, widget and menu
build.sh           build, install and launch
make_icon.swift    draws the app icon
AppIcon.icns       app icon used in the build
AppIcon.png        the same icon, shown in this README
screenshot.png     widget screenshot, shown in this README
demo.gif           short demo recording, shown in this README
```

## Uninstall

1. Right-click the widget and turn off **Open at Login** if it is on.
2. Right-click → **Quit MacSys Status**.
3. Delete `/Applications/MacSys Status.app`.
4. Optionally remove its saved settings (position, opacity):

   ```bash
   defaults delete local.performancestatus
   ```

## Requirements

- macOS 13 Ventura or later
- Apple Silicon or Intel Mac

## Author

Made by **Ljubomir Sinadinovski** · [sinadino.com](https://sinadino.com)
