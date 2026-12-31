<div align="center">

# Glazelia

**A [Caelestia](https://github.com/caelestia-dots/shell)-style shell for Windows, built on [YASB](https://github.com/amnweb/yasb) 3.0**

A thin frame around your screen, panels that grow out of it, and colours taken from your wallpaper.

[![YASB](https://img.shields.io/badge/YASB-3.0%20alpha-8aadf4?style=for-the-badge&logo=qt&logoColor=white)](https://github.com/amnweb/yasb)
[![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078d4?style=for-the-badge&logo=windows11&logoColor=white)](https://www.microsoft.com/windows)
[![GlazeWM](https://img.shields.io/badge/GlazeWM-tiling-a6da95?style=for-the-badge)](https://github.com/glzr-io/glazewm)
[![matugen](https://img.shields.io/badge/matugen-Material%20You-f5a97f?style=for-the-badge)](https://github.com/InioX/matugen)
[![License: MIT](https://img.shields.io/badge/License-MIT-eed49f?style=for-the-badge)](LICENSE)

</div>

Glazelia is an independently maintained GlazeWM-first derivative of [yasbelestia](https://github.com/AshbornXS/yasbelestia), originally created by [AshbornXS](https://github.com/AshbornXS), maintained by [prettycation](https://github.com/prettycation). It supports GlazeWM, Wiri and LeopardWM with automatic selection and removes the built-in launcher.

## ✨ Features

- 🖼️ **Frame** – four bars drawn as one frame with rounded inner corners, on the main screen or on every screen.
- 🧩 **Workspaces** – [GlazeWM](https://github.com/glzr-io/glazewm), [Wiri](https://github.com/jolionlands/wiri) or [LeopardWM](https://github.com/jcardama/leopardwm) workspaces as pills. The active one shows its
  windows' icons. While no selected manager is connected, Windows' virtual desktops can be shown instead.
  The control above the workspaces indicates the focused container's split direction and opens controls for
  start, exit, reload, pause, horizontal/vertical splits, floating, fullscreen and editing GlazeWM's keybindings.
  Set `GLAZEWM_CONFIG_PATH` if you use a custom GlazeWM config path.
- 📌 **App bar** – your favourite apps, then the other open ones, one icon per app with a dot for its windows, under
  the workspaces; right-click one, or the active window, for its details.
- 🪟 **Active window** – icon and title, with a live thumbnail on hover.
- 🔊 **Status pill** – sound and microphone, network, Bluetooth (hidden without an adapter), battery, Logitech devices
  and notifications. The bar shows the lowest known charge among online Logitech devices. Choose **General → Logitech devices** for an icon instead.
- **Media widget** – enable **Apps & taskbar → Media widget** to show the current track. Hover for a vinyl cover,
  playback controls and a radial visualizer. It shares the player and timeline with Dashboard and Desktop.
- 📊 **Dashboard** – hover the top edge for an overview, media with synced lyrics,
  performance graphs with your disks' space and health, and the weather.
- **Desktop overlay** – a clock, system meters, an audio-reactive circle of fifths, and animated lyrics on the main screen.
- 🎛️ **Right edge** – notification toasts, a volume/brightness OSD, a session menu and a utilities panel with a control
  centre with 4 × 2 pages, Energy Saver, the Recycle Bin, battery history and updates (WinGet, Scoop and the theme, with a scrollable list),
  power mode and a Pomodoro timer. Scroll, drag or use the dots to switch tile pages.
- **Alarms and timers** – open the clock and select the alarm button to manage YASB alarms and countdowns.
- 📅 **Agenda** – the clock's calendar keeps your events, with times, repeats, reminders and colours, shows Google's or
  any calendar from its iCal link, imports and exports `.ics` files, and puts a dot on the clock before an event.
- 📝 **Notes and tasks** – hover the top edge's right end: quick notes to pin or edit in place, and tasks to tick
  off, shared with the Notes and Todo addons.
- 🌄 **Wallpapers** – a picker for pictures in your folders or a [Wallpaper Engine](https://www.wallpaperengine.io)
  playlist, drawn on the screen over the bottom bar: angled slices, a grid, a wall or a honeycomb, with favourites, a
  search, colour filters, shuffling, YASB's transitions and [Wallhaven](https://wallhaven.cc)'s pictures.
- 🎨 **Dynamic colours** – [matugen](https://github.com/InioX/matugen) turns the wallpaper into a Material You scheme
  for the bar and, when installed, [tacky-borders](https://github.com/lukeyou05/tacky-borders), independently of GlazeWM. Native GlazeWM border settings are not modified.
- 🤖 **Claude usage** – your Claude plan limits on the dashboard, from Claude Code's sign-in.

## Screenshots

[Original Yasbelestia screenshots](https://github.com/AshbornXS/yasbelestia#-screenshots) show the design this project is based on, not the current Glazelia layout. The independent repository omits the outdated documentation screenshots; images required by the welcome guide are retained.

## 📦 Requirements

- The latest [YASB 3.0 dev build](https://github.com/amnweb/yasb/releases/tag/dev) with DiskMonitor, LogitechMonitor and AlarmClock
- GlazeWM, Wiri or LeopardWM for tiling and workspaces (optional Windows virtual desktop fallback when disconnected)
- Fonts: [Rubik](https://fonts.google.com/specimen/Rubik) and [Material Symbols Rounded](https://fonts.google.com/icons),
  downloaded from Google's repositories and installed in Windows for your user on the first start, without
  administrator rights
- Windows' "Automatically hide the taskbar" on, as the frame takes the taskbar's place (the guide turns it on)
- matugen – `cargo install matugen` (looked up on the `PATH`, then in `~/.cargo/bin`)
- Optional: Wallpaper Engine, tacky-borders, Claude Code signed in for the Claude card, and
  [PawnIO](https://pawnio.eu) for the temperatures, clocks and voltages (see below)

### Optional Windows visual effects for LeopardWM

You can leave both effects off and still switch workspaces and match border colours to your wallpaper.
For smoother scrolling or a translucent overview, turn on the corresponding [Windows setting](https://support.microsoft.com/en-gb/accessibility/windows/make-it-easier-to-focus-on-tasks).

| Windows | Settings path | For animated scrolling and centring | For a translucent overview |
|---|---|---|---|
| 11 | Settings → Accessibility → Visual effects | Animation effects | Transparency effects |
| 10 | Settings → Ease of Access → Display | Show animations in Windows | Show transparency in Windows |

- **If windows jump into place**, run `lwm doctor` and check the Motion line. If it reports that Windows
  animation effects were off, check the setting above, run `lwm reload`, then run `lwm doctor` again.
  If motion is full, check the scroll and layout durations under `[animation]` in `config.toml`.
  LeopardWM may also skip animations on battery power or when energy saver is on.
- **If the overview looks opaque**, enable transparency for Acrylic. Windows may show open windows behind the
  cards. LeopardWM 0.4.7 has no separate wallpaper setting. For the lightest tint, set `background_opacity = 0`
  under `[overview]` in `config.toml`, run `lwm reload` and reopen the overview. The `render = "live"` option
  controls the window previews.

## 🚀 Install

```powershell
yasbc addons install https://github.com/prettycation/glazelia
```

It replaces your config folder, which YASB first saves as a ZIP file in `~\.config\yasb-backups`, and restarts YASB.
YASB warns first, as the theme isn't in YASB's reviewed addons. The bars appear on the main screen, and the welcome
guide opens. Glazelia uses its own addon ID, `prettycation.glazelia`, but keeps the existing
Yasbelestia data directory so settings, notes, wallpapers, and the agenda survive the change. Existing Yasbelestia installations can migrate by installing Glazelia using the command above (YASB backs up the configuration first).
Update from the utilities panel (checks this repository's default branch and asks before backing up
and replacing the config), or, if installed with the CLI, run `yasbc addons update prettycation.glazelia`.

Or with git, after backing up `~\.config\yasb`:

```powershell
git clone https://github.com/prettycation/glazelia "$env:USERPROFILE\.config\yasb"
yasbc reload
```

For a Git checkout, use `git pull` instead of the panel's theme installer if you want to retain the checkout.

### Desktop overlay

Glazelia loads the desktop overlay from `FrameDesktop` in `frame-top` → `widgets` → `center`.
To hide the overlay, remove that entry and run `yasbc reload`.

The current five-degree audio analyser, Windows work-area lookup and optional LX Music cache reader use
`python.exe` (Python 3.10 or newer) on PATH. These helpers use the standard library.
Desktop and Dashboard share one media session, playback clock, hardware monitor service and lyrics store.

A usable `%LOCALAPPDATA%/YASB/lyrics/Artist - Track.lrc` always wins, including a line-only file.
Glazelia supports LDDC's enhanced and word-timed formats. Without a local file, Glazelia compares
the LX Music cache entries for the recording and its linked sources.

Glazelia follows [Folia's selection approach](https://github.com/chthollyphile/folia-major/blob/345a61e5d58bcd9494c9e4443647742aecf493b2/src/utils/lyrics/autoMatchBestLyric.ts).
It shows line timing immediately and keeps looking for native word timing during playback.
It checks the title, artist credits, edition, album and duration against the Windows media session.
A single timestamp for an entire line or a short excerpt won't end the search. When better timing
arrives mid-line, the current highlight stays in place until the next cue or a seek.

Online lookup starts with NetEase Cloud Music, including YRC, and continues to QQ Music when needed.
Glazelia checks [AMLL](https://amll.dev) by NetEase ID, QQ mid and numeric ID before searching
by title and artist. [LRCLIB](https://lrclib.net) and Kuwo provide fallbacks when no timed lines were found.
Online searches can send track metadata to these services even when LX already has line timing.

To try your own NetEase-compatible API first, set `GLAZELIA_NETEASE_API` to its base URL and restart YASB.
The service needs to support `/cloudsearch` and `/lyric/new`. Public services remain available as fallbacks.

If you play music in Folia Desktop, you can also use its [local Lyrics API](https://github.com/chthollyphile/folia-major/blob/345a61e5d58bcd9494c9e4443647742aecf493b2/docs/lyric-api.md).
Turn on **Settings → Connections & integrations → Lyrics API → Enable** in Folia, set
`GLAZELIA_FOLIA=1` and restart YASB. Before public searches, Glazelia checks
`http://127.0.0.1:32109/v1/lyric` for the same playing song. It respects the clip start and
lyric offset and ignores synthetic word arrays when `wordByWord` is false. This optional integration
can use word timing from Folia's other providers. Glazelia does not decode QQ QRC or Kugou KRC directly.

The lyrics appear as staggered phrases with short guide marks and a timed highlight.
The desktop and dashboard share the same timing. When a line has no word timestamps,
Glazelia estimates them from nearby lines, punctuation and syllables. A matching romanization
track helps estimate Japanese kanji readings. Long gaps and held notes can still be inaccurate.
Provider word boundaries take priority. A single block covering the whole line from its
start still uses the estimate for multiple words, capped at the supplied end time.
Estimates stay out of the lyrics cache.

To disable all HTTP lookups for both views, including Folia's local API, set `fetchOnline` to `false` in
[`LyricsStore.qml`](widgets/Shared/LyricsStore.qml).

Independently enable or disable the clock, meters, fifths and lyrics in
[`FrameDesktop.qml`](widgets/FrameDesktop/FrameDesktop.qml). The overlay pauses when its hosting bar is hidden. Lowering the bar behind a fullscreen app leaves it running.
If Python is absent or below 3.10, the WASAPI analyser and LX cache helper stay disabled until YASB reloads; the other components remain available.

The official YASB 3 QML API currently exposes display bands rather than raw PCM or pitch-class/onset features. The original fifths analysis is retained until an upstream native interface can provide equivalent features without changing the visualization.

Version 8 upgrades version 7 and its patch revisions through **Utilities → Updates**. Update YASB first.
If you keep a custom `config.yaml`, add `FrameMedia` before `FrameSystray` in the left bar's `widgets.right` list to use the optional player.

### Package updates

The utilities panel uses YASB's Scoop and WinGet version checks every four hours, with Windows Update disabled.
WinGet entries must have matching package ID and installed version in its local installation tracking catalog;
catalog-less or version-mismatched entries are excluded. Scoop takes priority when its installed package
ID, suffix, or shortcut name matches WinGet's ID or display name, including held or up-to-date Scoop apps.
WinGet's private tracking schema may change; an unreadable catalog fails closed.
This cannot distinguish a manual install later explicitly upgraded through WinGet from an original WinGet install.

Scoop updates use the installed bucket's current manifest and installed manifest to check `admin`,
and always use `sudo scoop update` for the `noportable` bucket or global applications (with `--global`).
Other Scoop applications use ordinary `scoop update`. Ambiguous or unresolved manifests and missing
`sudo` are skipped, not silently updated without elevation. Update all uses the filtered list in one terminal.

## 👋 First start

A welcome guide opens on the first start. It checks what the theme needs, picks the settings, shows where things are
and offers the extras. The settings come in sections:

- **Weather & time**: the place, the units and the clock.
- **Colours & wallpaper**: dark or light, the colour scheme, where the wallpapers come from, the picker's layout and
  YASB's transition.
- **Apps & taskbar**: what the app bar holds and Windows' taskbar, shown, hiding itself or hidden while YASB runs.
- **Workspaces** lets you choose a window manager, hide empty workspaces and configure window icons and the virtual desktop fallback.
- **General**: the screens the frame is on, how long notification pop-ups stay, the screen recorder and YASB's update
  check.
- **Shortcuts**: the wallpapers, the session menu and the dashboard.

After an update it shows what changed instead. The bar menu opens the guide, its settings and the changes again.
The settings (the colour scheme included), notes, tasks and what the theme remembers are kept in YASB's data folder,
`%LOCALAPPDATA%\YASB\data`, so updates of the theme keep them.

The version is `version` in [manifest.json](manifest.json) and the notes are in [changelog.json](changelog.json): for a
new release, raise the one and add an entry to the other. For fixes within the same release, increment
`revision` in `manifest.json` instead; the Utilities panel compares both fields (missing revision means 0).
YASB's own addon CLI only checks the release version, so use the Utilities panel or reinstall the repository for same-version fixes.

## ⌨️ Usage

| Where / key | What |
|---|---|
| Top edge, middle | Dashboard |
| Top edge, right end | Notes and tasks (click in the panel to type) |
| Right edge, middle | Volume and brightness |
| Right edge, bottom | Utilities |
| `Alt+Shift+U` (GlazeWM) or `Alt+Shift+P` (Wiri and LeopardWM) | Session menu |
| `Alt+B` | Wallpaper picker on the screen under the pointer |
| Right-click a bar | Bar menu, with the welcome guide and what's new |

The shortcuts change in the guide's settings, under Shortcuts, where the dashboard can have one too.

### Fullscreen apps

Glazelia keeps the frame visible during window animations and workspace changes. When the foreground app
covers an entire screen, all four bars on that screen move behind it. They return when the app leaves
fullscreen or loses focus to an ordinary window. This also works when the same window changes size.

If you maintain your own `config.yaml`, keep `FrameWallpaperSync` on the top bar and set
`hide_on_fullscreen: false`, `always_on_top: true` and `reserve_space: true` on all four bars.
The wallpaper helper listens for window events and checks the visible bounds. This avoids false
fullscreen notifications from Windows during transitions. Restart YASB after updating the helper.

## Window managers

Choose **Settings → Workspaces → Window manager**. **Auto** checks connected managers in order of preference
(GlazeWM, Wiri, LeopardWM). While YASB is running, the panel remembers the last connected manager during reconnects.
Run only one tiling manager at a time. You can enable **Virtual desktops** as a fallback.
Turn on **Hide empty workspaces** to show only the active workspace and workspaces with windows.

### Switching managers and restoring the last choice

The **Switch to** buttons in the top-left menu and **Start** for LeopardWM use PowerShell 7
(`pwsh.exe` on PATH) and `%USERPROFILE%\Documents\Scripts\Switch-WindowManager.ps1` from
[dotfiles PR #21](https://github.com/prettycation/dotfiles/pull/21). You can also start a manager yourself and let **Auto** connect.

To restore your choice at sign-in, run the same script without arguments from your login task.
The dotfiles startup script already does this. It keeps any running manager. Otherwise, an explicit
selection in Settings takes priority. In **Auto**, the script tries the last successful menu switch
before falling back to the first available manager. A temporary fallback preserves your saved choice.

### LeopardWM integration (v0.4.7)

Put `leopardwm.exe` and `lwm.exe` on PATH. Select **LeopardWM** or leave **Auto** on.
The switch script checks that `%APPDATA%\leopardwm\config\config.toml` is readable before stopping the current manager.
If you place `shortcuts.ahk` beside it, the script validates and starts it with
`%ProgramFiles%\AutoHotkey\v2\AutoHotkey64.exe`. Standard user permissions work for ordinary windows.
Windows can [block simulated input to elevated applications](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput#remarks).

See [Windows visual effects](#optional-windows-visual-effects-for-leopardwm) for scrolling and overview settings.

When LeopardWM is connected and selected, Glazelia uses the primary screen's wallpaper to colour the focused window's border.
With `active_border = true` in `[appearance]`, Glazelia updates the existing six-digit `active_border_color` in
`%APPDATA%\leopardwm\config\config.toml` and runs `lwm reload` if the colour changes.

### Wiri integration (v0.3.1)

Put `wiri.exe` and `wiri-ctl.exe` on PATH. Select **Wiri** or leave **Auto** on.
The existing widget names `FrameGlazeWM` and `FrameGlazeWMControl` are kept for configuration compatibility.

The Wiri control panel supports launching, graceful exit, reload, overview, floating, fullscreen, preset width,
centring and tab layout. Workspace switching uses exact workspace IDs, including on secondary displays.
The event store and native icon integration are adapted from [yasb-wiri](https://github.com/prettycation/yasb-wiri)
(MIT). There is no extra widget to install.

If a screen's friendly name differs from Wiri's Win32 device name, set `wiriOutputName: "DISPLAY2"` on that
workspace widget instance. Use the actual output returned by `wiri-ctl workspaces`. Glazelia leaves the screen
unassigned when several displays match.

Wiri defaults to Alt+B for wallpapers and Alt+Shift+P for the session menu. You can edit these independently of
the GlazeWM shortcuts. Leave Alt+B unbound in Wiri itself to let Glazelia handle it. Alt+Shift+U remains available
for Wiri workspace movement. The old Alt+Shift+B default migrates once. Other custom shortcuts stay unchanged.

Optional wallpaper-driven Wiri colours are **off by default**. To opt in, add the following after your layout in Wiri's config and enable **Wiri wallpaper colours** under Colours & wallpaper.

```kdl
include optional=true "glazelia-colours.kdl"
```

The theme writes only the generated include next to the actual Wiri config (or `WIRI_CONFIG` / `NIRI_CONFIG`). It changes focus-ring, tab-indicator and insert-hint colours. Your native border settings, widths and spacing stay intact. Turning the setting off clears only the managed include and restores your own layout colours. Tacky-borders continues to work independently.

## 🌄 Wallpapers

The guide's settings pick the source, the folder, the layout (slices, grid, wall or honeycomb) and the transition, both
also in the picker. Or set
`source` at the top of [FrameWallpapers.qml](widgets/FrameWallpapers/FrameWallpapers.qml):

| `source` | Shows |
|---|---|
| `auto` (default) | Wallpaper Engine when it is installed, folders otherwise |
| `folders` | Pictures in `folders` (your Pictures folder when empty) |
| `wallpaperengine` | The Wallpaper Engine playlist named in `playlist` (`YASB`; every wallpaper until it exists) |

Use the arrow keys or the wheel to browse. Outside text fields, `H` and `L` also move left and right.
Press Enter or click the selected picture to set it. Press F or right-click to mark it as a favourite.
F2 renames it and pressing Delete twice moves your own picture files to the Recycle Bin. The globe searches Wallhaven (safe for
work only), with filters for category, sorting, ratio and smallest size under the tune button; a picture you set or save
goes to a `Wallhaven` folder in the wallpaper folder.

Choose Drops, Dive or Transform along with the previous transitions for one display or all displays.
Glazelia looks for Wallpaper Engine in the running process and Steam libraries. Set `WALLPAPER_ENGINE_HOME`
to the folder containing `wallpaper64.exe` to override detection. Leave **Override wallpaper** off to avoid flicker.
Switching from Engine to a picture through the picker closes Engine on all displays to prevent grey backgrounds.
The picker starts it again when you select an Engine wallpaper.

## 🌡️ Sensors

YASB supplies CPU frequency, GPU metrics including fan speed where available, and disk activity, space,
temperature, life, bytes written and power-on hours. While Performance is visible, one shared Windows storage
query per minute adds physical disk numbers, size and Windows health, including drives without letters.
Disks of the same model stay separate. Without a mapping, each native volume is shown separately.

Windows only gives the processor's sensors to administrators. With [PawnIO](https://pawnio.eu) installed
(`winget install namazso.PawnIO`), the guide's extras, or

```powershell
& "$env:USERPROFILE\.config\yasb\widgets\FrameDashboard\sensors.ps1" -Install
```

ask for administrator rights once, download [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor)'s
library (a pinned release, checked by its SHA256), copy it and the script to `%ProgramFiles%\yasbelestia` and register
a startup task that runs the script as SYSTEM. It writes CPU temperature, voltage and power plus supplemental SMART readings
to `sensors.json` every two seconds while the dashboard requests them. Spare-area and temperature alerts remain
available, and missing native disk readings fall back to this file. Version 6 sensor files remain readable. Run
`-Install` again to refresh an existing task for physical disk IDs and remove its old GPU polling.
`-Uninstall` removes the task and its files.

## 🎨 Colours

[FrameWallpaperSync](widgets/FrameWallpaperSync/FrameWallpaperSync.qml) watches Windows' wallpaper or the active
Wallpaper Engine project's preview on the primary screen and runs [matugen/apply.ps1](matugen/apply.ps1):

| Template | Writes |
|---|---|
| `yasb-theme.template` | `themes/matugen.qml` |
| `tacky-colors.template` | the colour lines of `~\.config\tacky-borders\config.yaml` |

Edit the templates, not their output. The scheme variant and dark/light mode are picked in the guide's settings and
kept with the other settings. To colour more apps, add a `matugen/local.ps1`; `apply.ps1` runs it with matugen's
path, the picture, the mode and the scheme, and git ignores it.

## 🗂️ Layout

```
config.yaml   bars and which widgets they hold
layouts/      the frame, its shared popout and edge drawers, the bar menu
themes/       matugen.qml, generated from the wallpaper
widgets/      one folder per widget; Frame* are this theme's
matugen/      templates and apply.ps1
```

Each widget's options are the properties at the top of its QML file.

## 💜 Credits

- [AshbornXS](https://github.com/AshbornXS), the original author of [yasbelestia](https://github.com/AshbornXS/yasbelestia) (MIT).
- [Caelestia](https://github.com/caelestia-dots/shell), the design this follows
- [YASB](https://github.com/amnweb/yasb) by amnweb: `FrameMenu.qml` is based on its bar menu, and from its
  [addons](https://github.com/amnweb/yasb-addons), `HistoryGraph.qml` comes from hwmonitor, `PomodoroTimer.qml` from
  pomodoro, `claude-usage.ps1` from Claude Usage, `AgendaStore.qml` and `agenda.js` from Agenda, and `NotesStore.qml`
  and `TodoStore.qml` from Notes and Todo, which keep the same files, so those addons' widgets show the same notes and
  tasks
- [skwd-wall](https://github.com/liixini/skwd-wall) by liixini (MIT): the idea of the wallpaper picker's slices,
  favourites and Wallhaven search
- [Drives](https://github.com/avodahrwx/yasb-addons-drives) by avodahrwx (MIT): `drives.ps1` and the disks' warning
  levels
- [Rubik](https://github.com/googlefonts/rubik) (SIL Open Font License 1.1) and
  [Material Symbols](https://github.com/google/material-design-icons) (Apache License 2.0), both by Google
- [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) (Mozilla Public License 2.0),
  whose library the sensors use, downloaded when they're installed

## 📄 License

Distributed under the MIT License. The original copyright notice (Copyright (c) 2026 AshbornXS) and license are retained in [LICENSE](LICENSE). Incorporated third-party licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
