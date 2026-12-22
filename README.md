# Notchly

[![CI](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml/badge.svg)](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml)

A MacBook notch panel for music, files and shortcuts. Built by **xom9k** with SwiftUI and AppKit.

**[Download Notchly for macOS](https://github.com/dxom9kl/Notchly/releases/latest)** · macOS 14+ · Apple silicon and Intel · English and Ukrainian

<p align="center"><img src="docs/overview.png" width="514" alt="Notchly with music controls, three shortcuts and a clock"></p>

## Install

1. Download the **macOS-universal.zip** asset from the [latest release](https://github.com/dxom9kl/Notchly/releases/latest).
2. Quit any previous version, unzip the archive and move **Notchly.app** to **Applications**.
3. Open Notchly. Hover over the notch, click the Notchly icon in the menu bar or press **Control + Option + O**.

This build is ad hoc signed and has not been notarized by Apple. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it.

## Features

- Control Spotify, Apple Music and YouTube in Chrome or Safari. Some browser controls depend on macOS Automation permissions and the active playback queue.
- Drop files onto the notch, then drag them into another app or share them with AirDrop.
- See the charge of your AirPods when they connect and when it runs low. It stays beside the camera while no music is playing.
- Open **Settings → Advanced Settings** to customize size, corners, opacity, hover timing, shortcuts and the clock, which can show your own photo. Switch languages using the gear icon.

[Preview the customization window](docs/settings.png)

## Updates

Install 1.4.0 or newer manually once. [Sparkle](https://sparkle-project.org/) checks for signed updates every hour while Notchly is running. You choose when to install. Right-click the menu bar icon to check now, or manage automatic checks under **Advanced Settings → About Notchly**.

## Privacy

Settings, notes, file references and the clock photo stay on your Mac. Media detection can read browser tab URLs and fetch artwork from YouTube or Spotify. The AirPods charge comes from the macOS system report, needs no Bluetooth permission and isn’t saved. Update checks contact GitHub. Camera, calendar and clipboard history are optional.

## Build

With Xcode Command Line Tools and the macOS 26 SDK installed, run the following from the repository root. The build script downloads Sparkle 2.11.0 and verifies its SHA-256 checksum.

```sh
./test.sh
./build.sh
open .build/Notchly.app
```

For a universal binary, run `ARCHS="arm64 x86_64" ./build.sh`. Maintainers use `./package.sh` with the release signing key in macOS Keychain to prepare the ZIP and signed feed.
