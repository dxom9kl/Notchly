# Notchly

[![CI](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml/badge.svg)](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml)

A MacBook notch panel for music, files, apps and the menu bar. Built by **xom9k** with SwiftUI and AppKit.

**[Download Notchly for macOS](https://github.com/dxom9kl/Notchly/releases/latest)** · macOS 14+ · Apple silicon and Intel · English and Ukrainian

<p align="center"><img src="docs/overview.png" width="514" alt="Notchly with music controls, six apps and a clock"></p>

## Install

1. Download the **macOS-universal.zip** asset from the [latest release](https://github.com/dxom9kl/Notchly/releases/latest).
2. Quit any previous version, unzip the archive and move **Notchly.app** to **Applications**.
3. Open Notchly. Hover over the notch, click the Notchly icon in the menu bar or press **Control + Option + O**.

Notchly is signed with its own certificate and has not been notarized by Apple. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it.

## Features

- Control Spotify, Apple Music and YouTube in Chrome or Safari. Some browser controls depend on macOS Automation permissions and the active playback queue.
- Drop files onto the notch or paste them with **Command + V**, then drag them into another app or share them with AirDrop.
- Follow browser downloads beside the camera and find the finished files in Files. This works with browsers that report downloads to macOS, such as Chrome and Safari.
- Watch the processor, memory and temperature on the Monitor page or in the menu bar.
- Hide the menu bar icons and open their apps from the Monitor page. This needs the Accessibility permission.
- See the charge when you connect MagSafe or USB-C, and when your AirPods connect or run low.
- Keep up to six apps on Home, search the others and bring back what you copied earlier.
- Open **Settings → Advanced Settings** to customize size, corners, opacity, hover timing, apps and the clock, which can show your own photo. Switch languages using the gear icon.

<p align="center"><img src="docs/monitor.png" width="514" alt="The Monitor page with the processor, memory, temperature and hidden menu bar icons"></p>
<p align="center"><img src="docs/charging.gif" width="500" alt="A charger snaps on, the ring fills up and the hamster wakes up"></p>

[Preview the customization window](docs/settings.png)

## Updates

Install 1.4.0 or newer manually once. From 1.6.1 on, updates keep the permissions that you gave Notchly. [Sparkle](https://sparkle-project.org/) checks for signed updates every hour while Notchly is running. You choose when to install. Right-click the menu bar icon to check now, or manage automatic checks under **Advanced Settings → About Notchly**.

## Privacy

Settings, file references, pictures you paste, pinned clips and the clock photo stay on your Mac. Media detection can read browser tab URLs and fetch artwork from YouTube or Spotify. The charge, the monitor’s numbers and the progress of downloads come from macOS, need no permission and aren’t saved. Update checks contact GitHub.

Clipboard history is optional. It lives only in memory and skips what password managers mark as private. The Accessibility permission is optional too. Notchly uses it only to list and open the hidden menu bar icons.

## Build

With Xcode Command Line Tools and the macOS 26 SDK installed, run the following from the repository root. The build script downloads Sparkle 2.11.0 and verifies its SHA-256 checksum.

```sh
./test.sh
./build.sh
open .build/Notchly.app
```

For a universal binary, run `ARCHS="arm64 x86_64" ./build.sh`. Maintainers use `./package.sh` with the release signing key in macOS Keychain to prepare the ZIP and signed feed.
