<p align="center">
  <img src="docs/banner.avif" width="100%" alt="Notchly. Your notch has a new boss.">
</p>

<p align="center">
  A notch for quick actions, a Dock for your workspace and Studio for screenshots and recordings.
</p>

<p align="center">
  <a href="https://github.com/dxom9kl/Notchly/releases/latest/download/Notchly.dmg"><img src="docs/download.png" width="280" alt="Download Notchly for Mac"></a>
</p>

<p align="center">
  macOS 14 or newer · Apple silicon and Intel · English, Ukrainian and Russian
</p>

<p align="center">
  <img src="docs/demo.avif" width="100%" alt="The notch opens under the pointer and shows Home. Two fingers turn the pages to files and music, and the menu below opens the monitor, the limits of AI agents, the clipboard and apps">
</p>

## Notchly 2.0.10

[Download 2.0.10](https://github.com/dxom9kl/Notchly/releases/download/v2.0.10/Notchly.dmg) · [Release notes and checksums](https://github.com/dxom9kl/Notchly/releases/tag/v2.0.10) · [Setup guide](docs/customization.md#dock-and-studio)

Press **⌃⌥O**, then **⌘,** to open Advanced Settings. The notch works on its own. Turn on **Dock** when you want a second place to reach your apps and widgets.

- **Dock** can sit at the bottom or on either side, also in the place of the one from macOS. Icons grow the same way, you pull them to another place, and apps that let you choose their icon show it here too. Right-click a running app to hide its icon or quit it. Pick a layout per display, choose from 22 themes and 80 widget variants, and add a pet. Enable **Window switcher** to use ⌥Tab in one of six layouts.
- **Live Activities → Placement** gives volume, brightness, playback, the keyboard layout, coding agents and Notchly’s own cards a place each. Keep questions at the camera and send volume to the bottom, or choose the reverse.
- **Studio** opens local images and movies. Annotate a screenshot right where you selected it, recognize text, stitch a scrolling capture or edit a recording and export it as MP4 or GIF.

> [!IMPORTANT]
> System key handling and hiding the macOS Dock start **off** each time, unless you turn on **Always on** or **Hide it again after a restart**. To replace volume or brightness keys or ⌘Tab, enable **Permissions → System keys** for this session. Opening System Settings turns it off again. ⌥Tab works independently.
>
> An earlier Preview lost clicks and keystrokes after Accessibility was revoked on macOS 27.2.1. The cause is still unconfirmed. Quit Notchly before changing its Accessibility permission. Avoid testing revocation on a Mac you rely on.

[Dock guide (RU)](docs/dock.ru.md) · [Local widgets (RU)](docs/local-widgets.ru.md) · [Studio (RU)](docs/studio.ru.md) · [Verification and limits (RU)](docs/v2-testing.ru.md)

### New in 2.0.10

**Watch a clip, then edit where you paused.** In Finder, right-click an MP4, M4V or MOV file and choose **Open With → Notchly**. Use **Space** to pause, **←** or **→** to skip five seconds and **⌘E** to start editing at that point in Studio. Open several clips together to play them in sequence.

For double-click playback, choose your formats in **Advanced Settings → Screenshots → Files → Open by default…**. Installing the update leaves your existing Finder defaults alone. [Player controls and settings](docs/customization.md#videos-from-finder)

**A quieter Dock.** While **Hide the macOS Dock** is on, Notchly asks macOS to stop icons from bouncing through the bar when apps request attention. Banners, sounds and badges keep their settings.

### In 2.0.9

**Minimize windows toward your Notchly icons.** In **Advanced Settings → Dock**, turn on **Hide the macOS Dock**, then **Minimize into Notchly icons**. Try the yellow window button or **⌘M**. macOS handles the animation. Notchly stays centered and keeps your icon order as apps open and quit. No screen capture is needed.

This optional mode backs up your pins and temporarily rearranges the hidden system Dock on the main display. Layout changes can restart it. The match count in Settings shows how many app targets line up. [Setup, limits and how to switch it off](docs/customization.md#minimize-into-notchly-icons)

### In 2.0.8

**Keep your Mac awake for a task.** Right-click the Notchly menu bar icon. Start a timer, choose a running task or set a rule for future downloads, builds and calls. You can keep the display on separately and stop Awake at a battery level you choose. Leave the lid open.

<p align="center">
  <img src="docs/demos/v2/awake-timer.png" width="602" alt="Awake with a 30-minute timer, quick controls and six menu bar icons">
</p>

Use the pencil to choose up to four quick controls. Switch audio outputs, start a 25-minute Focus session or hide your desktop widgets during a presentation. The chain button matches the notch, including Liquid Glass on supported Macs. [Using Awake](docs/customization.md#awake-and-quick-controls)

**Widgets on your desktop.** Right-click a Dock widget and choose **Pin to desktop**. Drag it into place and adjust its size in **Desktop widgets**.

**Menu bar and charging.** On macOS 27, hidden icons can reappear temporarily during calls, on battery, with an external display or while their app is active. Plugging in brings back the hamster and charging card even in Focus and Present.

### In 2.0.7

**Jump back to your project.** Enable **Codex** or **Claude Code** in Agents, then hover over the pixels in the notch or Dock. The card shows the project folder and the app that launched the session. Click to return to the task. When several sessions are running, choose one from the list. [How session matching works](docs/customization.md#agent-activity)

<p align="center">
  <img src="docs/demos/v2/agent-glass.png" width="328" alt="Compact Notchly project card for Codex running from ChatGPT">
  <img src="docs/demos/v2/agent-projects.png" width="312" alt="Choose between two Codex sessions launched from different apps">
</p>

Choose **Badge only** before sharing your screen to hide project names, launch apps and questions. Turn off **Project and launch app** to keep the previous shortcut to Agents.

**Less work during interactions.** Window lookups, temporary file transfers and local track preparation move off the main thread. The bubble loads visible thumbnails first. Home skips the per-app process scan. Studio reuses work when stitching long captures and exporting freeze frames. [Performance audit and test notes (RU)](docs/performance-audit-2.0.6.ru.md)

### In 2.0.6

Share files from the bubble, preview a new name or make a temporary ZIP. Use Smart Shelf to search and pin files, and open Monitor Pro from the CPU tile to see app usage and network activity.

### In 2.0.5

**Draw where you took the screenshot.** Press **⇧⌘S** and select an area. The background stays frozen while you mark it up. Press **⌘C** to copy the result, or choose **Open in Studio** to keep editing with your layers and undo history. [Choose how Studio opens and closes](docs/customization.md#draw-on-it).

**Glass that stays steady.** Open a widget or hover over a running app. The Dock keeps its material as the card opens. On supported Macs, clear glass bends the background smoothly through the centre of the card. The glass effect uses no screen capture.

<p align="center">
  <img src="docs/demos/v2/region-studio.png" width="52%" alt="Studio tools beside a selected area on a frozen music player demo">
  <img src="docs/demos/v2/popup-glass.png" width="44%" alt="GitHub widget above the Dock with curved background lettering and sharp controls">
</p>

### Dock and Studio demos

These silent clips use sample data. The first three show the Dock. The fourth is a short export from Studio.

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/demos/v2/dock.avif" width="100%" alt="The icons of the Dock grow under the pointer. A timer opens from its tile, starts with ten minutes and folds back into the Dock">
      <a href="docs/demos/v2/dock.mp4">Open the timer · MP4</a>
    </td>
    <td width="50%" valign="top">
      <img src="docs/demos/v2/nova.avif" width="100%" alt="The hamster walks along the Dock, eats an apple, gets a heart and falls asleep">
      <a href="docs/demos/v2/nova.mp4">Meet Nova · MP4</a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/demos/v2/indicators.avif" width="100%" alt="Volume and brightness appear above the Dock, followed by a running agent, its question and a completion check">
      <a href="docs/demos/v2/indicators.mp4">See the indicators · MP4</a>
    </td>
    <td width="50%" valign="top">
      <img src="docs/demos/v2/studio.avif" width="100%" alt="An exported sample recording zooms in on a checklist, shows clicks and a title, and the hamster waves from the camera circle">
      <a href="docs/demos/v2/studio.mp4">Watch a Studio export · MP4</a>
    </td>
  </tr>
</table>

[More videos](docs/customization.md#video-index)

### Live Activities in the Dock

Keep agent questions at the camera and send brightness, playback and keyboard layout changes to the bottom. In **Live Activities → Placement**, each group has its own position and preview button.

<p align="center">
  <a href="docs/demos/v2/themed-indicators.mp4"><img src="docs/demos/v2/indicator-glass.png" width="660" alt="Brightness at 78 percent above a Vivid Dock. The glass shows through the GitHub contribution graph."></a>
</p>

[Watch six examples · 12 seconds](docs/demos/v2/themed-indicators.mp4) · [Set up indicators and widgets](docs/customization.md#popups)

### Custom Dock themes

<p align="center">
  <img src="docs/zxc-bottom.png" width="100%" alt="The ZXC Ghoul theme on a bottom Dock: black with crimson light, a character at each end and matching icons">
</p>

**ZXC Ghoul** pairs a black Dock and crimson lighting with artwork at both ends and over 100 hand-drawn icons. For other apps, Notchly uses the app’s own icon to create a silver and crimson design. It fits the [bottom](docs/zxc-bottom.png), [left](docs/zxc-left.png) and [right](docs/zxc-right.png) edge, and your clicks land where they did before. Choose it under **Dock → Themes → Immersive themes**. [How the theme works](docs/customization.md#zxc-ghoul)

Or put together a look of your own in **Workshop**. Start from one of the icon styles, replace single icons with your pictures and export the set as a `.notchlyicons` file to keep or share. Turn off **Match theme** to combine it with any theme. The icons in the Finder stay as they are.

## Features

The short demos use sample data. Open an MP4 to pause or replay a step.

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/screenshots.avif" alt="An area is chosen and floats over the desktop with its tools. Two private lines are hidden, an arrow and a highlighter are drawn, and the picture is copied">
      <p><b>Screenshots</b><br>Press ⇧⌘S and drag an area or click a window. Add arrows, text and numbered steps, hide private details, and the finished picture is on your clipboard.</p>
      <a href="docs/customization.md#screenshots">Take a screenshot</a>
    </td>
    <td width="50%" valign="top">
      <img src="docs/screenshots-page.png" alt="The last screenshots as cards in the notch, with buttons for an area, the screen and text">
      <p><b>Your last screenshots</b><br>The last thirty wait in the notch. Click one to copy it, drag it into another app, draw on it again or pin it above your windows. ⌃⇧⌘S copies the text from any part of the screen.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/demos/agent-questions.mp4"><img src="docs/demos/agent-questions.avif" alt="Hovering over an orange pixel question mark reveals a question from Claude Code. A checkmark appears when the turn finishes."></a>
      <p><b>Agents Pro</b><br>Hover over the pixel question mark to see what Codex or Claude Code is asking. Answer in the original app or terminal. See active sessions, remaining limits and a green check when a task finishes.</p>
      <a href="docs/customization.md#agent-questions">Try a question</a> · <a href="docs/demos/agent-questions.mp4">MP4</a> · <a href="docs/demos/activity.mp4">Activity demo</a>
    </td>
    <td width="50%" valign="top">
      <a href="docs/demos/drawer.mp4"><img src="docs/demos/drawer.avif" alt="Two more apps are hidden in the settings, then the popup shows the hidden icons as a row and as a list."></a>
      <p><b>Menu bar</b><br>Choose which icons stay on the bar in macOS 27. The arrow opens just the hidden ones in a row, a grid or a list.</p>
      <a href="docs/customization.md#menu-bar">Organize icons</a> · <a href="docs/demos/drawer.mp4">MP4</a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/demos/popups.mp4"><img src="docs/demos/popups.avif" alt="Volume, brightness and AirPods drop out of the notch as pixels, as a smooth bar and as a ring."></a>
      <p><b>Popups</b><br>Choose where volume, brightness, playback, the keyboard layout and agents appear. Keep the big cards with the hamster, or choose a segmented bar, a smooth bar or a ring below the camera.</p>
      <a href="docs/customization.md#popups">Preview cards</a> · <a href="docs/demos/popups.mp4">MP4</a>
    </td>
    <td width="50%" valign="top">
      <a href="docs/demos/tabs.mp4"><img src="docs/demos/tabs.avif" alt="The tab bar switches from Glass to Pearl to Line, Files disappears and comes back, and Home changes its place."></a>
      <p><b>Tabs</b><br>Keep one to nine pages, change their order and pick a style. Swipes and keyboard shortcuts follow the same order.</p>
      <a href="docs/customization.md#tabs">Arrange tabs</a> · <a href="docs/demos/tabs.mp4">MP4</a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/demos/media.mp4"><img src="docs/demos/media.avif" alt="Three wave styles beside the camera, a pause symbol and separate switches for Safari, YouTube and YouTube Music."></a>
      <p><b>Playback</b><br>Pick the players and websites that appear beside the camera. The wave changes to a pause symbol when playback stops.</p>
      <a href="docs/customization.md#media">Filter sources</a> · <a href="docs/demos/media.mp4">MP4</a>
    </td>
    <td width="50%" valign="top">
      <img src="docs/sound.avif" alt="The volume appears beside the camera, then a list in the player moves the sound from the speakers to AirPods">
      <p><b>Volume and sound</b><br>The volume appears beside the camera while you change it. In the player you move the sound to other speakers or headphones.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/bubble.avif" alt="A dragged file is shaken, a bubble appears, keeps the file and gives it away again">
      <p><b>A bubble for files</b><br>Shake a file while dragging it to collect it in a floating bubble. Choose a messenger, set names for sharing or make a temporary ZIP without leaving the bubble.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/agents.avif" alt="Rings show how much of the Claude and Codex limits is left">
      <p><b>AI limits</b><br>Check your remaining Claude and Codex allowances and see when they reset. DeepSeek, Kimi, MiniMax and OpenRouter work with an API key.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/music.avif" alt="A song plays beside the camera, the notch opens into a player and pauses it">
      <p><b>Music</b><br>Spotify, Apple Music and YouTube in Chrome or Safari, with the cover right beside the camera.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/lyrics.avif" alt="The lyrics open beside the player, follow the song and then fill the whole panel">
      <p><b>Lyrics</b><br>Press the letter L beside the title. The lines follow the song, a click on one jumps there, and they can fill the whole panel.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/monitor.avif" alt="The monitor opens and follows the processor, memory and temperature">
      <p><b>Monitor</b><br>Choose CPU, memory and temperature readings for the menu bar. Click the CPU tile marked <b>Pro</b> to see the top five apps by CPU or memory and live upload and download graphs.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/downloads.avif" alt="A download counts up beside the camera and drops out as a finished file">
      <p><b>Files and downloads</b><br>Drop files onto the notch or paste them, then drag them into another app or send them with AirDrop. Click the sparkles to open Smart Shelf. Search by name or extension, filter by file type and pin files so they stay in reach as new downloads arrive.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/charging.avif" alt="A charger snaps on, the ring fills up and the hamster wakes up">
      <p><b>Charging</b><br>Connect MagSafe or USB-C, and the hamster shows the charge, the power and the time left.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/airpods.avif" alt="AirPods connect and the notch shows the charge of both buds and the case">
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

### Meet the hamster

<p align="center">
  <a href="docs/demos/live-hamster.mp4"><img src="docs/demos/live-hamster.avif" width="640" alt="The hamster looks around, types, tilts its head, waves, nods along to music and sleeps."></a>
</p>

Add **Hamster** to Home and click it for a wave. It types while an agent works and tilts its head when a question arrives. [Choose how it moves](docs/customization.md#live-hamster) · [Watch the six expressions](docs/demos/live-hamster.mp4)

<details>
<summary>Meet the hamster in Music and Files</summary>

| Music | Files |
| --- | --- |
| ![The hamster wears headphones on a vinyl record](docs/demos/empty-music.png) | ![The hamster peeks out of a lavender folder beside Choose files and Paste](docs/demos/empty-files.png) |
| The record appears when the player has neither cover art nor an app icon. | The folder appears when the shelf is empty and no downloads are in progress. |

</details>

## Share files from the bubble

1. Shake a file as you drag it. Drop more files onto the bubble, then click it to see the list. Check individual files to send a selection. With nothing checked, the whole list is selected.
2. **Rename** changes the names used for sharing. Type a single name or use the name, number and date buttons for a batch. Review the preview and press Return to apply or Esc to cancel. The originals keep their names.
3. **ZIP** asks for a name inside the bubble. The new archive includes the chosen names and is selected on its own. Click a messenger or drag the selection into a chat. Some apps ask you to choose a chat and paste or drag the files yourself.
4. Collapsing the bubble keeps the archive. Closing it removes the archive and any temporary copies made for sharing. Finish the transfer first. To keep a copy, choose a destination under **Folders** or move it to **Files** before closing.

## Make it yours

Open the panel with **⌃⌥O**, then press **⌘,** for Advanced Settings. Press **⌘F** to find a setting, even if its tab is hidden. The [settings guide](docs/customization.md) covers [screenshots](docs/customization.md#screenshots), [agent activity](docs/customization.md#agent-activity), [menu bar icons](docs/customization.md#menu-bar), [popups](docs/customization.md#popups), [tabs](docs/customization.md#tabs) and [playback](docs/customization.md#media).

Per-app hiding requires macOS 27. Earlier systems use a divider. On macOS 27 you can [keep icons hidden during audio calls](docs/customization.md#microphone-use-on-macos-27) with a blue microphone indicator beside the drawer. [Read the menu bar limitations](docs/customization.md#menu-bar) before enabling hiding, especially if you rely on system privacy indicators.

<p align="center">
  <img src="docs/clocks.png" width="100%" alt="Clocks for Home: a sky that follows the time of day, a dial, the hamster and your own photo">
</p>

Choose up to five parts for Home from music, apps, AI limits, the monitor, files, the clipboard, a clock and the live hamster. The clock can be a sky that follows the time of day, a dial, the hamster or your own photo. Adjust the size, corners, hover timing and vibration in Advanced Settings. Liquid Glass requires macOS 26 or newer. A black panel works on all supported versions.

Settings follow your Mac’s light or dark appearance. Use the language menu in the sidebar to switch between English, Ukrainian and Russian.

<p align="center">
  <a href="docs/demos/settings.mp4"><img src="docs/demos/settings.avif" width="640" alt="A search for brightness opens Live Activities, a search for theme opens the themes, and two of them are tried."></a>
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
| <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>9</kbd> | Open a visible page by its number |
| <kbd>⌘</kbd> <kbd>,</kbd> | Open Advanced Settings |
| <kbd>⌘</kbd> <kbd>←</kbd> and <kbd>⌘</kbd> <kbd>→</kbd> | Previous or next song |
| <kbd>Esc</kbd> | Close the panel |

These work in every app. Change or remove them under **Advanced Settings → Screenshots**.

| Keys | What they capture |
| --- | --- |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | An area or a window |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | The whole screen |
| <kbd>⌃</kbd> <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | The text in an area |

## Install

<p align="center">
  <img src="docs/install.avif" width="640" alt="The hamster is dragged into the Applications folder">
</p>

1. [Download Notchly](https://github.com/dxom9kl/Notchly/releases/latest/download/Notchly.dmg) and open the file.
2. Drag the hamster into **Applications**. If you open it right there instead, Notchly offers to install itself.
3. Open Notchly from **Applications**. Hover over the notch, click the hamster in the menu bar or press <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>O</kbd>.

> [!NOTE]
> Notchly is signed with its own certificate and has not been notarized by Apple. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it.

## Updates

[Sparkle](https://sparkle-project.org/) checks for signed updates every hour while Notchly is running, and you choose when to install them. To check now, right-click the Notchly menu bar icon, open **…** and choose **Check for Updates**. On 2.0.7 and earlier, the update command is directly in the right-click menu. Manage automatic checks under **Advanced Settings → About Notchly**.

If Notchly says that it can’t be updated where it was downloaded, or if it is older than 1.4.0, install the current version once as above. Your settings stay. Official versions signed by the same developer also keep permissions from 1.6.1 on. Local builds may require fresh approval. Installing an official update replaces any local changes to the app.

## Privacy

- **Local data.** Settings, file references, pasted or dropped pictures, pinned clips and the clock photo stay on your Mac. Clipboard history lives in memory and skips items marked private. Battery, system load and download progress come from macOS.
- **Screenshots and recordings.** Screen capture uses the macOS Screen Recording permission. Studio can also open local files. Text recognition runs on your Mac. Choosing Google translation sends the selected text to Google. An optional upload sends the chosen file to your configured service after confirmation. Layered projects can retain the original image under a mask. Review an exported copy before sharing it.
- **Agents.** Activity is opt-in. When enabled, Notchly reads local session events and keeps pending question previews in memory. Project previews show the folder name and launching app. Choose **Badge only** before sharing your screen. Notchly does not save or send conversation text. Codex limits come from local files. For Claude limits, **Connect Claude** installs a small plugin that records percentages and reset times. API keys stay in Keychain and go only to the selected provider.
- **Permissions.** Accessibility supports menu bar items, window actions, optional media keys and optional ⌘Tab handling. ⌥Tab uses a registered shortcut. Recording shortcut labels is a separate option that checks key codes and modifiers. Camera and microphone access depend on the chosen recording inputs. The input source indicator reads the layout name and identifier when the keyboard layout changes. Browser integration can read tab URLs and may need Automation permission.
- **Network use.** Preview skips update checks. Stable update checks contact GitHub. Weather widgets use Open-Meteo for the specified location, and the contributions widget requests the chosen public GitHub profile. Artwork may come from YouTube or Spotify. Balance checks contact the relevant provider. While lyrics are open, [LRCLIB](https://lrclib.net) receives the song title, artist and duration.

## Build

[![CI](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml/badge.svg)](https://github.com/dxom9kl/Notchly/actions/workflows/ci.yml)

Install Xcode Command Line Tools and the macOS 26 SDK. The build uses pinned, checksum-verified archives of Sparkle 2.11.0, SwiftTerm 1.21.0 and libwebp 1.6.0. Keep build products outside cloud-synced folders to prevent changes to Finder metadata during signing.

For a local Preview, run the following in the repository root. This builds and verifies an ad hoc universal ZIP without opening the app or starting an update. The output directory must be new.

```sh
export BUILD_DIR="$(mktemp -d "${TMPDIR%/}/Notchly.XXXXXXXX")"
./test.sh
NOTCHLY_PREVIEW=1 ARCHS="arm64 x86_64" ./build.sh "$BUILD_DIR/Notchly Preview.app"
bash scripts/preview-package.sh "$BUILD_DIR/Notchly Preview.app" "$BUILD_DIR/preview"
```

The normal build uses `./build.sh`. For a universal build of the stable channel use `ARCHS="arm64 x86_64" ./build.sh`. Maintainers use `./installer.sh` for a disk image and `./package.sh` with the release signing identity and Sparkle key to prepare distribution artifacts.

<p align="center">
  Built by <b>xom9k</b> with SwiftUI and AppKit.
</p>
