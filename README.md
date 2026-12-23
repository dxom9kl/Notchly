<p align="center">
  <img src="docs/banner.gif" width="100%" alt="Notchly. Your notch has a new boss.">
</p>

<p align="center">
  Music, files, a system monitor, the limits of your AI agents and hidden menu bar icons, one hover away.
</p>

<p align="center">
  <a href="https://github.com/dxom9kl/Notchly/releases/latest/download/Notchly.dmg"><img src="docs/download.png" width="280" alt="Download Notchly for Mac"></a>
</p>

<p align="center">
  macOS 14 or newer · Apple silicon and Intel · English and Ukrainian
</p>

<p align="center">
  <img src="docs/demo.gif" width="100%" alt="The notch opens under the pointer and shows Home. Two fingers turn the pages to files and music, and the menu below opens the monitor, the limits of AI agents, the clipboard and apps">
</p>

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/bubble.gif" alt="A dragged file is shaken, a bubble appears, keeps the file and gives it away again">
      <p><b>A bubble for files</b><br>Shake a file while you drag it and a bubble appears beside the pointer. It floats above your windows and keeps the files until you drag them where they belong.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/agents.gif" alt="Rings for Claude and Codex usage limits">
      <p><b>AI limits</b><br>See how much of your Claude and Codex allowances remains and when they reset. DeepSeek, Kimi, MiniMax and OpenRouter work with an API key.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/music.gif" alt="A song plays beside the camera and the notch opens into a player">
      <p><b>Music</b><br>Spotify, Apple Music and YouTube in Chrome or Safari, with the cover right beside the camera.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/lyrics.gif" alt="The lyrics open beside the player, follow the song and then fill the whole panel">
      <p><b>Lyrics</b><br>Press the letter L beside the title. The lines follow the song, a click on one jumps there, and they can fill the whole panel.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/sound.gif" alt="The volume appears beside the camera, then a list in the player moves the sound from the speakers to AirPods">
      <p><b>Volume and sound</b><br>The volume appears beside the camera while you change it. In the player you move the sound to other speakers or headphones.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/downloads.gif" alt="A download counts up beside the camera and drops out as a finished file">
      <p><b>Files and downloads</b><br>Drop files onto the notch or paste them, then drag them into another app or send them with AirDrop. Finished downloads are waiting there too.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/monitor.gif" alt="The monitor with the processor, memory and temperature">
      <p><b>Monitor</b><br>Processor, memory and temperature on one page. You can keep the numbers in the menu bar as well.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/menubar.gif" alt="Icons leave the menu bar and move into Notchly">
      <p><b>A tidy menu bar</b><br>Choose which icons to hide. The arrow beside Notchly opens just the hidden icons.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/charging.gif" alt="A charger snaps on, the ring fills up and the hamster wakes up">
      <p><b>Charging</b><br>Connect MagSafe or USB-C, and the hamster shows the charge, the power and the time left.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/airpods.gif" alt="AirPods connect and the notch shows the charge of both buds and the case">
      <p><b>AirPods</b><br>The hamster puts on headphones when your AirPods connect and tells you when they run low.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/clipboard.png" alt="Copied text, a link, a picture and a color as cards">
      <p><b>Clipboard</b><br>Bring back the text, links, pictures and colors that you copied earlier, and pin what you need often.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/apps.png" alt="Installed apps with a search field">
      <p><b>Apps</b><br>Keep up to six favorites on Home and find the others by name.</p>
    </td>
  </tr>
</table>

Some browser controls depend on the Automation permission and the active playback queue. Download progress works with browsers that report it to macOS, such as Chrome and Safari. Opening the hidden menu bar icons needs the Accessibility permission. With it the volume appears in the notch instead of the indicator of macOS, without it beside that one. Lyrics come from the open library LRCLIB, which doesn’t know every song. Codex shows its limits by itself. For Claude press **Connect Claude** on the Agents page and start a new chat on its Code tab or in the terminal. Liquid Glass needs macOS 26, and older versions get a black panel.

### Choose what appears in the player

Go to **Advanced Settings → Media → Music players**. This list contains recognized music players installed on this Mac, such as Apple Music and Spotify. The **Apps** tab still holds the full application catalog.

**Browsers and websites** has separate switches for Safari, Google Chrome, YouTube, YouTube Music and other websites. Try turning off **YouTube** during a video. The player should disappear or switch to another source while the video keeps playing.

With site filters on, Notchly hides browser audio it cannot identify. macOS may ask for Automation access. If the browser permits playback-state queries, Notchly checks the active YouTube video about every quarter second. Otherwise it follows audio output, which can stay active after a pause. The Music and Spotify apps also send playback notifications. A pause briefly replaces the wave with a pause symbol.

Choose **Aurora**, **Ribbon** or **Dots** in Media. These animations indicate playback without sampling sound. **Compact notch** controls visibility and motion. Reduce Motion keeps the wave still.

### Watch a task

In **Advanced Settings → Agents**, try **Preview activity**, then turn on Codex, Claude Code or both. Blue pixels on the left mean Codex is working. Orange pixels on the right mean Claude Code is working. A number shows concurrent sessions. A percentage shows how much remains in the most restrictive known limit. Click the indicator to see all limits and reset times. A completed turn gets a green checkmark for three seconds. You can switch off the checkmark separately. The preview uses sample data.

Activity is opt-in and independent of the usage limits plugin. It reads event metadata from local session files under `~/.codex/sessions`, `~/.claude/projects` and `~/.claude/sessions`. The activity monitor never stores or sends conversations. It stops showing a silent session after three minutes. Missing logs, long silent operations or a change in a client's log format can cause a missed indicator. A checkmark reports the end of a turn. You still need to verify the result.

### Organize the menu bar

In **Advanced Settings → Menu bar**, enable **Hide menu bar icons**. Grant Accessibility to let Notchly find status items and open their menus. For a locally signed build, use **Show in Finder** to identify the running copy. If an older build already has access, remove that entry in System Settings → Privacy & Security → Accessibility, add the current copy and click **Check again**.

**macOS 27**. Run Notchly from /Applications. Set each running third-party status app to **Menu bar** or **Hidden**. For example, choose **Hide all**, then set two apps to **Menu bar** to keep those two alongside Notchly. An app and its nested menu helpers move as a group. Notchly checks for icons emerging from overflow for a few seconds after **Hide all**. Any apps you restore stay visible, as do newly launched apps. **Show all** clears the saved choices. Turning hiding off restores the bar and keeps the choices for later.

Click the arrow beside Notchly, right-click the notch or use **Open popup**. Choose **Icons**, **Grid** or **List**. The popup contains only hidden items, with search above ten items. Clicking one temporarily makes its original available and asks the app to open its menu. Some apps require a second click on the original. Right-click a hidden icon and choose **Keep in menu bar** to restore it.

This feature uses an undocumented, reversible macOS 27 menu visibility interface. It checks compatibility at runtime. [System limitations](https://github.com/consolelabs/hidden/blob/develop/docs/macos27-known-limits.md) include Focus, Now Playing, live activities, some privacy indicators, and items from outside /Applications disappearing during filtering. Notchly reads device busy flags and suspends hiding during detected camera or microphone use. This does not detect screen recording. Turn hiding off to restore all system indicators. The system overflow chevron can still appear when the remaining items do not fit.

**macOS 26 and earlier**. Click **Show** for 30 seconds, then ⌘-drag movable icons left of the divider to hide them or to its right to keep them visible. The Left and Right controls add shortcuts for hidden items beside Notchly. Choose Popup to remove the shortcut.

### Choose the tabs

Right-click the tab bar and choose **Customize tabs**, or open **Advanced Settings → Tabs**. Set a count from one to eight, toggle individual pages and reorder them. The active label and pin button have separate switches. Swipes and number shortcuts follow the visible order. With the panel focused, **⌘,** opens Advanced Settings even if the Settings tab is hidden.

## Make it yours

Use ⌘F in Advanced Settings to search for a section or setting. Settings follow the Mac’s appearance. The notch keeps its dark background around the camera.

<p align="center">
  <img src="docs/clocks.png" width="100%" alt="Clocks for Home: a sky that follows the time of day, a dial, the hamster and your own photo">
</p>

Home shows up to five parts, and you choose them: music, apps, AI limits, the monitor, files, the clipboard and a clock. The clock can be a sky that follows the time of day, a dial, the hamster or your own photo. **Settings → Advanced Settings** also has Liquid Glass as clear or as dark as you like, plain black, the size, corners, hover timing and vibration. Switch languages using the gear icon.

<p align="center">
  <img src="docs/settings.png" width="640" alt="Advanced Settings with a live preview of the notch">
</p>

## Trackpad and keyboard

Swipe left or right with two fingers over the panel to turn its pages.

Press <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>O</kbd> or click the panel, and Notchly listens to the arrow keys.

| Keys | What they do |
| --- | --- |
| <kbd>←</kbd> <kbd>→</kbd> | Turn the pages |
| <kbd>↑</kbd> or <kbd>↓</kbd>, then all arrows | Go into a page and move between its buttons |
| <kbd>Return</kbd> | Press the button |
| <kbd>Space</kbd> | Pause the music, or select a file |
| <kbd>Delete</kbd> | Take a file or a clip out of Notchly |
| <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>8</kbd> | Open a visible page by its number |
| <kbd>⌘</kbd> <kbd>,</kbd> | Open Advanced Settings |
| <kbd>⌘</kbd> <kbd>←</kbd> and <kbd>⌘</kbd> <kbd>→</kbd> | Previous or next song |
| <kbd>Esc</kbd> | Close the panel |

## Install

<p align="center">
  <img src="docs/install.gif" width="640" alt="The hamster is dragged into the Applications folder">
</p>

1. [Download Notchly](https://github.com/dxom9kl/Notchly/releases/latest/download/Notchly.dmg) and open the file.
2. Drag the hamster into **Applications**. If you open it right there instead, Notchly offers to install itself.
3. Open Notchly from **Applications**. Hover over the notch, click the hamster in the menu bar or press <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>O</kbd>.

> [!NOTE]
> Notchly is signed with its own certificate and has not been notarized by Apple. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it.

## Updates

[Sparkle](https://sparkle-project.org/) checks for signed updates every hour while Notchly is running, and you choose when to install them. Right-click the hamster in the menu bar to check now, or manage automatic checks under **Advanced Settings → About Notchly**.

If Notchly says that it can’t be updated where it was downloaded, or if it is older than 1.4.0, install the current version once as above. Your settings stay. Official versions signed by the same developer also keep permissions from 1.6.1 on. Ad hoc builds can require another authorization. Installing an official update replaces changes specific to this fork.

## Privacy

- **Stays on your Mac:** settings, file references, pictures you paste or drop, pinned clips and the clock photo.
- **Isn’t saved:** the charge, the monitor’s numbers and the progress of downloads. They come from macOS and need no permission.
- **AI limits:** Notchly reads those of Codex and Claude from files on your Mac. For Claude it adds a small plugin after you press Connect, which writes down only the percentages and the time of the reset. API keys stay in the Keychain, and each one goes only to its own service.
- **Is optional:** clipboard history, which lives only in memory and skips what password managers mark as private, and the Accessibility permission, which Notchly uses only to list and open the hidden menu bar icons and to take the volume keys over.
- **Goes online:** update checks contact GitHub, artwork can come from YouTube or Spotify, and services with your API key are asked for the balance while you look at it. While lyrics are open, [LRCLIB](https://lrclib.net) gets the title, the artist and the length of the song.
- **Reads browser tabs:** media detection can see their URLs to find out what is playing.

## Build

[![CI](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml/badge.svg)](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml)

With Xcode Command Line Tools and the macOS 26 SDK installed, run the following from the repository root. The build script downloads Sparkle 2.11.0 and verifies its SHA-256 checksum.

```sh
./test.sh
./build.sh
open .build/Notchly.app
```

If the checkout is in a folder synced by iCloud or another file provider, it can reattach Finder metadata while the app is being signed. Keep the build products in a local directory to avoid a “resource fork, Finder information” error.

```sh
export BUILD_DIR="$(mktemp -d "${TMPDIR%/}/Notchly.XXXXXXXX")"
./test.sh
./build.sh
open "$BUILD_DIR/Notchly.app"
```

For a universal binary, run `ARCHS="arm64 x86_64" ./build.sh`. `./installer.sh` puts the built app into a disk image. Maintainers use `./package.sh` with the release signing key in macOS Keychain to prepare the image, the ZIP and the signed feed.

<p align="center">
  Built by <b>xom9k</b> with SwiftUI and AppKit.
</p>
