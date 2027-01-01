# Customize Notchly

Open the panel with **⌃⌥O** and press **⌘,**. In Advanced Settings, **⌘F** focuses search. Try a feature name such as **brightness**, **YouTube** or **вкладки**. Press **Return** to open the first match or **Esc** to clear the query.

[Dock and Studio](#dock-and-studio) · [All videos](#video-index) · [Screenshots](#screenshots) · [Agent activity](#agent-activity) · [Questions](#agent-questions) · [Hamster](#live-hamster) · [Menu bar](#menu-bar) · [Popups](#popups) · [Tabs](#tabs) · [Media](#media)

The videos use Notchly’s views with sample data. Some show selected controls next to the result to make changes easier to follow.

## Dock and Studio

1. In **Advanced Settings → Dock**, turn on the bar and choose an edge. Leave **Hide the macOS Dock** off to keep both bars. If you enable it, Notchly temporarily changes the system Dock’s auto-hide settings and shrinks its icons to keep them out of the way in Mission Control. [Minimize into Notchly icons](#minimize-into-notchly-icons) uses a different size to line up the icons. Quitting Notchly or turning off the bar restores the previous settings.
2. In **Workspaces**, create a layout for a project. Drag in an app or folder, add a timer in **Widgets** and choose a look under **Themes**. **Displays** lets you assign a different layout to a second screen. **Pets** places a companion on the bar.
3. In **Window switcher**, enable ⌥Tab. Hold Option, press Tab to move forward or Shift-Tab to move back, then release Option. Escape cancels. Try the six layouts with an ordinary app open.
4. In **Live Activities → Placement**, choose which indicators and cards appear at the top and which appear at the bottom. Use the preview controls to check each location. For a sample question, choose **Agents → Try a question**. You answer real requests in the original coding app.
5. In **Screenshots**, open Studio and choose an existing image or movie. Try annotating a copy or trimming a short clip. Check the exported file before sharing. Editable projects can preserve content hidden by a mask. Capturing a new screen or recording requires Screen Recording permission.

Press an icon and pull it to another place, right in the Dock or in **Workspaces**. The others make room. Pulled far away from the Dock and let go, it leaves the Dock. An app that only runs stays in the Dock once you put it among the others. In apps that let you choose their icon, the choice shows here too: when the app draws it with a Dock plug-in, like ChatGPT, or brings several icons and notes the chosen one in its settings. Only what those settings say about an icon is read. For any other app, pick a picture in **Workshop → Apps**.

**System keys** and **Hide the macOS Dock** are off at first. Only enable **Permissions → System keys** if you want Notchly to handle supported media keys or replace ⌘Tab. Opening System Settings, losing Accessibility or a system interruption turns interception off. It can be turned back on as soon as System Settings is no longer in front. With **Always on** the keys come back by themselves then and after a restart, and **Hide it again after a restart** does the same for the macOS Dock. Neither happens after an unexpected quit.

**Dock → When you point at an icon** decides what happens under the pointer. **Magnify** lets the neighbors grow too, **One icon** leaves them alone, **Wave** lifts the row, and **Off** keeps everything still. The slider below sets how far it goes.

**Icon size** ends where all your icons still fit on that edge, and the number is their real size. When you add more, icons shrink down to 24 points before anything moves into the **…** menu. The line under **Maximum length** says how much of the edge the Dock takes now.

Notchly’s Dock leaves the display while an app is in full screen. Move the pointer to the edge to bring it back. It stays in screenshots and recordings like everything else on the screen. To leave it out, turn on **Studio → Hide Notchly’s Dock**.

On macOS 27, **Hide the macOS Dock** also delays the system Dock when you push the pointer against the edge in full screen. This keeps it from appearing ahead of Notchly. Turning the option off or quitting restores the previous delay. Notchly leaves managed and host-specific settings alone.

While the system Dock is hidden, Notchly temporarily turns off its icon bounce for apps requesting attention. Notification sounds, banners and badges keep their settings. Turning off **Hide the macOS Dock** or quitting Notchly restores your previous bounce preference. If you change that preference yourself while Notchly is running, your change takes priority.

> [!WARNING]
> An earlier Preview on macOS 27.2.1 lost mouse clicks and keyboard input when Accessibility was revoked. Its cause is unconfirmed. Quit Notchly before changing that permission. Do not try to reproduce this on a primary Mac.

### Minimize into Notchly icons

1. On the main display, place Notchly on the same edge as the macOS Dock. Enable **Hide the macOS Dock**, then **Minimize into Notchly icons**. This option is off by default. Accessibility lets Notchly read icon positions.
2. Give the system Dock a few seconds to restart. Try minimizing one window with the yellow button and another with **⌘M**. macOS runs both animations. The feature does not capture window images or intercept the shortcut.
3. Check the count under the switch. A match means the center of the native tile falls within the resting Notchly icon along the screen edge. The window can finish moving just below the icon. Separate instances of one app can have different destinations. Icons in overflow and other displays may not line up.

Notchly keeps your layout centered. It adjusts the hidden macOS row when you launch or quit apps, change workspaces or resize the icons. The system Dock can restart during a change and may appear in Mission Control. Closing a window can leave its app running.

Notchly saves a local backup at `~/Library/Application Support/ua.obriy.notch/Backups/Native-Dock-pins.plist` before applying the temporary row. It checks for empty pin lists after the system Dock restarts and restores them from the saved session. It preserves nonempty lists edited elsewhere. Turn off **Minimize into Notchly icons** to remove the temporary row while keeping the system Dock hidden. To bring the system Dock back, turn off **Hide the macOS Dock** or quit Notchly.

### Apps running in the background

Right-click a running app’s unpinned icon in Notchly’s Dock.

- **Hide icon in Dock** leaves the app running. To bring the icon back, right-click the Dock and choose the app under **Hidden icons**.
- **Quit** asks the app to close normally.

Open **Dock → Contents and behavior → Manage…** in Advanced Settings to choose which icons appear or quit individual apps. Notchly remembers your choices. Hiding icons leaves Finder, pinned icons, ⌥Tab and the macOS Dock unchanged.

### ZXC Ghoul

![ZXC Ghoul on the bottom Dock](zxc-bottom.png)

[Left edge](zxc-left.png) · [Right edge](zxc-right.png)

Choose **Dock → Themes → Immersive themes → ZXC Ghoul**. Kaneki and Shadow Fiend sit at the ends of the bottom Dock or face the icons on a side Dock. The artwork uses spare space around the row. Click targets stay in place.

The theme has over 100 icons of its own, including ChatGPT, TextEdit, Figma and Little Snitch. Notchly draws new icons on graphite with silver and crimson details. When an app has no dedicated drawing, Notchly adapts its own artwork locally. A missing image shows the app’s initial. The mark under the icon still indicates a running app.

![ZXC Ghoul icons on the Vivid Dock with running indicators beneath the icons](zxc-apps.png)

To keep your current background, open **Dock → Workshop → Sets** and choose **ZXC Ghoul** under **Icon style**. Your individual Workshop overrides take priority. To use a different set with the Ghoul background, turn off **Match theme**. The icons in Finder and the macOS Dock stay unchanged.

### Videos from Finder

To try the player once, right-click an MP4, M4V or MOV clip in Finder and choose **Open With → Notchly**. Select several clips together to play them in order. Use **…** in the toolbar to jump to a clip or show its file in Finder.

| Key | Action |
| --- | --- |
| **Space** | Play or pause |
| **←** or **→** | Skip back or forward five seconds |
| **M** | Mute or unmute |
| **F** | Enter or leave full screen |
| **⌘E** | Open the clip in Studio at the current position |

To open videos with a double-click, go to **Advanced Settings → Screenshots → Files → Videos from Finder**. Select **Player**, click **Open by default…**, choose the formats and confirm any macOS prompts. Finder groups MPG4 with MP4 and QT with MOV. To change a format back, select a file in Finder, press **⌘I**, choose an app under **Open with** and click **Change All…**.

Select **Studio** instead of **Player** to open videos directly in the editor. This choice only affects videos sent to Notchly. Studio projects and recordings opened from History still go to the editor.

## Video index

These are silent recordings and exports with sample data. Select a video to replay it.

| Feature | Videos |
| --- | --- |
| Dock and Studio | [Timer](demos/v2/dock.mp4) · [Nova](demos/v2/nova.mp4) · [Bottom indicators](demos/v2/indicators.mp4) · [Studio export](demos/v2/studio.mp4) |
| Coding agents | [Activity](demos/activity.mp4) · [Question and completion](demos/agent-questions.mp4) · [Hamster](demos/live-hamster.mp4) |
| Notch and menu bar | [Hidden icons](demos/drawer.mp4) · [Popups](demos/popups.mp4) · [Music](demos/media.mp4) · [Tabs](demos/tabs.mp4) · [Settings](demos/settings.mp4) |

## Screenshots

<p align="center">
  <img src="screenshots.avif" width="640" alt="An area is chosen and floats over the desktop with its tools. Two private lines are hidden, an arrow and a highlighter are drawn, and the picture is copied">
</p>

| Keys | What happens |
| --- | --- |
| **⇧⌘S** | The screen freezes. Drag an area or click a window. |
| **⌥⇧⌘S** | The whole screen is captured at once. |
| **⌃⇧⌘S** | Drag over a picture, a video or a window, and the words in it are copied as text. |

The first time macOS asks for **Screen Recording**. Allow Notchly in **System Settings → Privacy & Security** and open it again. Notchly captures only when you press one of these keys or a button on the Screenshots page.

> [!NOTE]
> **⇧⌘S** is Save As in some apps, and Notchly takes these keys while it runs. Under **Advanced Settings → Screenshots**, click a shortcut to record another one, or click **✕** to remove it.

### Choose an area

The magnifier shows single pixels and their color. Press **C** to copy the color, **T** to switch to text and **Space** for the whole screen. **Esc** or a right click cancels. To adjust the edges before the picture is taken, turn on **Confirm selection** under **Advanced Settings → Screenshots**.

### Draw on it

With **Edit after capture** and **Studio** selected under **Advanced Settings → Screenshots → Afterwards**, the area stays where you selected it. The rest of the display stays frozen and dimmed. Draw on the selection and press **⌘C**. Only the annotated area goes to the clipboard.

Choose **Open in Studio** to continue in a window with the same layers and undo history. To start in a floating window every time, turn off **Annotate in place**. To keep drawing after a copy, turn off **Dismiss selection after copying**. If you enabled the editor’s general close-on-copy option, turn that off first.

| Key | Tool | Key | Tool |
| --- | --- | --- | --- |
| **A** | Arrow | **H** | Highlighter |
| **L** | Line | **T** | Text |
| **R** | Rectangle | **N** | Steps 1, 2, 3 |
| **O** | Oval | **B** | Hide details |
| **P** | Pen | **V** | Move what you have drawn |

Press **Return** to copy and save the picture. **⌘S** asks where to save it, **⌘P** keeps it above all windows, **⌘Z** takes a step back, and **⌘0** shows the whole picture again. The other tools are in the [Studio guide (RU)](studio.ru.md).

For the full-screen tools, choose **Afterwards → Editor → Full screen** in the screenshot settings. There the oval is **E**, **Tab** changes the color, and **[** and **]** the size.

### Find it again

The Screenshots page keeps the last 30. Click a card to copy the picture or drag it into another app. The buttons on a card draw on it again, pin it, show it in the Finder or move it to the Trash. New files go to **Pictures → Notchly** unless you choose another folder.

Under **Afterwards** you decide whether Notchly opens the drawing tools, copies the picture, saves a file and shows a card.

## Agent activity

[Watch Codex and Claude Code work together](demos/activity.mp4)

1. Open **Agents → Preview activity** to see a sample without starting a session.
2. Enable **Codex**, **Claude Code** or both. Start a local coding task in a desktop app or terminal.
3. Look for blue pixels on the left for Codex and orange on the right for Claude Code. A count means several sessions are active. A percentage shows the smallest remaining allowance across known limits.
4. With **Project and launch app** enabled, hover over a working badge to see the project folder name and the app that started it. Click to switch to the session. If several sessions are active for that agent, choose a row. This works both at the camera and above the Dock.
5. Turn off **Project and launch app** to use the badge as a shortcut to Agents or its settings. **Show when a task finishes** keeps a green check visible for three seconds.

Activity works independently of usage limits. Codex reports limits through its local files. For Claude limits, click **Connect Claude** on the Agents page and start a new session on the Code tab or in a terminal.

### Agent questions

<p align="center">
  <a href="demos/agent-questions.mp4"><img src="demos/agent-questions.avif" width="580" alt="Hover over a pixel question mark to see which menu bar style Claude Code is asking about."></a>
</p>

Click **Agents → Try a question**. An orange **?** appears on the right of the camera for 15 seconds. Hover over it or click it to open a sample. Move away to close the card.

For real questions, enable **Codex** or **Claude Code**. The badge responds to explicit requests for input in local coding sessions, such as `request_user_input`, `request_user_input_async` and `AskUserQuestion`. A question mark in ordinary chat text does not trigger it.

| Agent questions | What you see |
| --- | --- |
| **Show text** (default) | Hover to read up to 400 characters. Use the arrows to switch between pending questions. |
| **Badge only** | The pixel mark stays visible. The card omits the question text. |
| **Off** | Activity, remaining limits and completion checks still work. |

**Open session** can open a Codex desktop thread by ID. For a terminal or editor session Notchly uses the launching app. With existing Accessibility permission, it can select a window or native tab when its title uniquely matches the project. If no specific match is available, it brings the identified app to the front. Use **Refresh sessions** if Notchly could not identify the source. Notchly never answers or approves an action for you.

Notchly keeps previews in memory and excludes an open question card from its own screenshots. Other screen recorders and video calls may still show it. Choose **Badge only** to hide question text, project names and launch apps before sharing. **Off** hides questions but leaves the project setting unchanged. If you upgrade from a version without this setting and had **Off** or **Badge only** selected, project previews start disabled.

### If a task disappears

Choose **Refresh sessions**. Notchly also checks for missed events automatically and after wake. It looks for local session updates under `~/.codex/sessions`, `~/.claude/projects` and `~/.claude/sessions`. Regular ChatGPT and Claude chats and remote sessions without local records are outside its scope.

Completion and cancellation take effect when the session reports them, and closing Claude Code clears its badge right away. A turn that has been silent for 30 minutes expires so an abandoned session can clear. Long silent tasks, missing logs and changes to the session format can affect detection.

## Live hamster

Under **Home**, select **Hamster**. If you already have five parts, deselect one first. Click the hamster to say hello. It reacts to playback and local agent activity. [Watch all six expressions](demos/live-hamster.mp4)

Switch off **Compact notch → Live hamster** for the static illustrations. Motion also pauses in Low Power Mode, with Reduce Motion, or while the panel is hidden.

## Menu bar

[Watch two icons move into the drawer](demos/drawer.mp4)

> [!IMPORTANT]
> On macOS 27 the per-app filter uses an undocumented system interface. It can also hide Focus, Now Playing, live activities, some privacy indicators and items outside `/Applications`. By default Notchly temporarily restores icons during camera or microphone use. It cannot detect screen recording. **Turn off Hide menu bar icons to restore all indicators.** Your choices are saved. See the [known macOS 27 limitations](https://github.com/consolelabs/hidden/blob/develop/docs/macos27-known-limits.md).

### Awake and quick controls

Right-click the Notchly icon or open **Advanced Settings → Menu bar → Awake and quick controls → Configure**. Option-click the icon to repeat the last timer or stop Awake. The **…** button opens the full menu.

- **Timer** starts a 15, 30 or 60 minute session, runs until you stop it, or ends at a time you choose. Use **+15 min** to extend a countdown. **Keep the screen on** controls display sleep separately. Leave your MacBook open.
- **Tasks** lists detected activities. Select the ones that should keep the Mac awake. The session lasts until the last selected task finishes.
- **Rules** starts Awake automatically for selected activities. You can restrict automatic rules to power adapter use and choose a low battery cutoff. A timer and a rule can run together. Stopping just the timer leaves the rule running.

<p align="center">
  <img src="demos/v2/awake-rules.png" width="602" alt="Awake rules for agents, builds, calls, downloads, power, video conversion, displays and presentations">
</p>

Use the pencil in **Quick controls** to pin one to four actions. **Focus** quiets incidental Notchly cards for 25 minutes while keeping agent questions available. **Present** hides desktop widgets and quiets questions too. Charging and hardware indicators stay available in both modes. These controls leave macOS Focus settings unchanged.

Choose the chain icon to match the notch or select Liquid Glass, dark or light for Awake. The six menu bar icons reflect session status. To restore the original artwork, open **Advanced Settings → Menu bar** and choose the hamster portrait.

### Choose what stays visible

Open **Menu bar** and turn on **Hide menu bar icons**. Allow Accessibility for the running copy so Notchly can find icons and open their menus.

On macOS 27, use **When…** on a hidden item to show it while the app is active, on battery, with an external display or during calls. **No rule** removes the exception without changing your layout.

For first-time setup, click **Allow…** in **Menu bar**. A small guide opens beside **System Settings → Privacy & Security → Accessibility**.

<p align="center">
  <img src="accessibility-guide.png" width="336" alt="The Accessibility guide shows an old Notchly Beta entry and a draggable tile for the running Notchly app in Applications.">
</p>

The tile points to the running app, even after a rename. For a first grant, drag the tile into the list. If you need to remove an obsolete entry or change an existing grant, quit Notchly first. Only remove the outdated entry. Reopen the installed copy from Applications after closing System Settings.

- **macOS 27.** Run Notchly from `/Applications`. For each running third-party status app, choose **Menu bar** or **Hidden**. To leave just two apps beside Notchly, choose **Hide all** and put those two back on the menu bar. A brief second scan picks up items emerging from overflow. Apps you restored stay visible. New apps start visible. Helpers such as the ones in ChatGPT and Little Snitch follow their parent app.
- **macOS 26 and earlier.** Click **Show** to reveal icons for 30 seconds. Hold **⌘** and drag a movable icon left of the divider to hide it or right to keep it visible. **Left** and **Right** add a shortcut beside Notchly. Choose **Popup** to remove the shortcut. [See hidden icons in an earlier release](menubar.gif).

Choose **Classic**, **Meters** or **Rings** and show the CPU, RAM and temperature readings that matter to you. The drawer button can be an arrow, three dots or four tiles. Changing its appearance keeps your selection.

### Microphone use on macOS 27

Turn on **Menu bar → Keep icons hidden during microphone use** to keep your selection in effect during audio calls. A small blue dot beside the drawer means the microphone is in use. Click the dot or the arrow to open hidden icons. The dot can replace the system microphone badge while filtering is active. Turn this option off if you need the native microphone controls.

Notchly checks whether an input device is in use without recording audio. It restores the native menu if the camera is active, device status is unclear or it cannot confirm the dot is visible on every display. Your selection is saved.

### Open hidden items

Click the drawer button, right-click the notch or choose **Open popup**. **Icons**, **Grid** and **List** show only hidden items from running apps. A search box appears when more than ten items are hidden. Click an icon to temporarily reveal the original and open its menu. Some apps need a second click on the original. On macOS 27, right-click an item and choose **Keep in menu bar** to restore it permanently.

### Recover a selection on macOS 27

| What you see | What to do |
| --- | --- |
| The drawer button is missing | Press **⌃⌥O**, then **⌘,**. Under **Menu bar**, click **Restore button** to reattach it without losing your choices. |
| You clicked **Show all** or **Hide all** by mistake | Click **Restore previous selection** to undo the last bulk edit. **Show all** clears the selection. Switching hiding off preserves it. |
| A closed app is missing | Reopen it and use **Refresh icons**. Its saved choice applies again when the status icon returns. |
| **Selected to hide** appears | Hiding is paused or unavailable. Read the message above the list. A green check confirms that macOS accepted the selection. |
| Selected icons remain visible and Monitor shows an amber **ⓘ** | Hover over **ⓘ** to see why. If Notchly is running from Downloads or a disk image, quit it, move it to **Applications** and reopen it there. Your selection is saved. |
| Accessibility still shows as unavailable | Click **Allow…** to reopen the guide. If dragging is unavailable, choose **Show in Finder** and use **+** in Accessibility to add the same copy. Turn it on and click **Check again**. |

A [background CoreSpeech stream](https://github.com/Ebullioscopic/Atoll/issues/967) is ignored only when it has no attached input and all input devices report that they are idle. The system overflow chevron can still appear when the remaining items do not fit.

## Popups

Open **Advanced Settings → Live Activities**. Each row under **Placement** has a **Top** or **Bottom** choice and a button to try it. Volume and mute share a position, as do display and keyboard brightness. Playback keys, input source, agents and Notchly cards each have their own row.

Try moving **Input source** to the bottom. The slim card shows the layout name and a globe. Playback keys show the action, while brightness and volume show a level. The bottom cards follow the Dock theme assigned to that screen, including when the Dock is hidden. To compare themes, choose **Vivid** and then **Train** and try the same example.

[Watch the 12-second demo](demos/v2/themed-indicators.mp4) · [Input source on glass](demos/v2/indicator-language.png) · [Keyboard light on Train](demos/v2/indicator-keyboard.png)

Glass themes let the Dock show through the GitHub graph and other widget tiles. macOS **Reduce transparency** keeps the background solid.

[Watch the popups in three styles](demos/popups.mp4)

<p align="center">
  <img src="popup-volume.png" width="416" alt="Volume at 19 percent with both coding agents visible above the meter">
</p>

**Detailed cards** are on at first: AirPods, charging, downloads and limits come as big cards with pictures, and the volume stays beside the camera. Choose **Pixels**, **Smooth** or **Ring** to get compact cards below the camera instead.

Pick a duration, select an example and click its preview button. This uses the card layout without changing a device setting. An open panel shows its cards below the tabs. While an agent badge is beside the camera, the volume moves below it.

- **System indicators** cover volume and mute, display brightness, keyboard light, playback keys and the input source. All five are on at first. If you have changed this page before, your choices stay. **Enable all** turns on the five switches and leaves system key handling unchanged.
- **Notchly cards** group AirPods, charging, downloads and screenshots. Agent limits follow the **Agents** position.

Handling supported volume and brightness keys requires Accessibility and the **System keys** switch for the current session. Brightness uses optional system interfaces for compatible built-in displays and keyboards. Unsupported devices keep their normal controls. Other apps’ notifications and some macOS overlays may still appear. Download progress depends on the browser reporting it to macOS.

### Downloads and iCloud Drive

Opening an online-only file can look like a new download. When macOS identifies an iCloud Drive retrieval, Notchly skips its progress, completion card and shelf entry. Browser downloads saved to a synced folder still appear when a temporary filename or recent browser metadata identifies them. Some apps omit this information.

## Tabs

[Watch the tab bar change its style, its pages and their order](demos/tabs.mp4)

Right-click the tab bar and open **Visible tabs** to turn individual pages on or off. **Customize tabs** opens the full settings. Keep at least one tab and use the arrows to reorder pages. Swipes and **⌘1** through **⌘9** follow the visible order. The shortcuts work while the panel has focus.

Choose **Glass**, **Pearl** or **Line**. The active label and pin button have separate switches. If the Settings tab is hidden, **⌘,** still opens Advanced Settings.

## Media

[Watch the three waves and the switches for websites](demos/media.mp4)

**Media → Music players** lists recognized music apps installed on your Mac, such as Apple Music and Spotify. **Other apps** covers everything else that plays, like VLC, Podcasts or Firefox. The **Apps** tab still holds the full application catalog.

Under **Browsers and websites**, Safari, Google Chrome, YouTube, YouTube Music and other sites have independent switches. Try turning off **YouTube** during a video. Its player should leave the notch or switch to another source while the video keeps playing.

If a site filter is active, Notchly hides browser audio it cannot identify. macOS may request Automation access. When the browser permits playback-state queries, Notchly checks the active YouTube video about every quarter second while the notch shows it. Otherwise it follows audio output, which can stay active briefly after a pause. Apple Music and Spotify also send playback notifications.

Choose **Aurora**, **Ribbon** or **Dots**. These animations indicate playback without sampling sound. A pause briefly replaces the wave with a pause symbol. **Compact notch** controls visibility and motion. Reduce Motion keeps the wave still.

Open the player’s output list to switch speakers or headphones. If several apps are playing, you can choose which one to control. [See the output list](sound.avif).

[Back to the README](../README.md)
