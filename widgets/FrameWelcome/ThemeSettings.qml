pragma Singleton

import "../../layouts"
import QtQuick
import Yasb
import Yasb.Common

// The theme's settings, picked in the welcome guide and read by the widgets as their defaults, and what it remembers,
// all kept in settings.json in the theme's data folder (%LOCALAPPDATA%\YASB\data) so an update of the theme doesn't
// reset them. The weather's place is kept by YASB's weather service instead.
QtObject {
    id: settings

    readonly property ThemeDataFolder dataFolder: ThemeDataFolder { widget: "FrameWelcome" }
    readonly property string file: dataFolder.file("settings.json")
    // Earlier versions kept the settings straight in %LOCALAPPDATA%\YASB, the oldest in two files; they move in here
    readonly property string oldFile: "%LOCALAPPDATA%/YASB/yasbelestia.json"
    readonly property string oldSettingsFile: "%LOCALAPPDATA%/YASB/yasbelestia-settings.json"
    readonly property string oldPinFile: "%LOCALAPPDATA%/YASB/yasbelestia-media-pin.txt"
    // Earlier versions kept the scheme and mode in matugen/scheme.txt, in the theme's folder
    readonly property string oldSchemeFile: decodeURIComponent(Qt.resolvedUrl("../../matugen/scheme.txt").toString()
        .replace(/^file:\/\/\/(?=[A-Za-z]:)/, "").replace(/^file:/, ""))

    // One installation check for all screens, the picker and the guide.
    readonly property Process check: Process {
        command: ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
            decodeURIComponent(Qt.resolvedUrl("setup-check.ps1").toString().replace("file:///", ""))]
        format: "json"
        timeout: 15000
    }
    readonly property string engine: check.data?.wallpaperEngine || ""

    // metric or imperial
    property string units: "metric"
    // auto (as Windows shows the time), 24h or 12h
    property string clock: "auto"
    // What the utilities' record toggle drives: nvidia (Alt+F9), obs (OBS Studio) or windows (Xbox Game Bar, Win+Alt+R)
    property string recorder: "nvidia"
    // The password of OBS's WebSocket server, "" when its authentication is off; kept here, out of the theme's files
    property string obsPassword: ""
    // Where the wallpaper picker's pictures come from: auto, folders or wallpaperengine
    property string wallpaperSource: "auto"
    // The folder the picker shows pictures from, "" for your Pictures folder
    property string wallpaperFolder: ""
    // How the wallpaper picker shows them: "slices" (a carousel), "grid", "wall" or "hex" (a honeycomb)
    property string wallpaperLayout: "slices"
    // The transition YASB plays before it sets a picture: circle, circle_top, diamond, split, zoom, hyperspeed,
    // sweep, drops, dive, transform or ""
    property string wallpaperTransition: "circle"
    // The Material You scheme and dark or light mode matugen draws the wallpaper's colours with
    property string scheme: "scheme-smart"
    property string schemeMode: "dark"
    property bool appBarFavorites: true
    property bool appBarOpen: true
    // Windows' taskbar hidden for good, not only hiding itself, while YASB runs (taskbar.ps1)
    property bool hideTaskbar: false
    // The icons of the active workspace's windows in its pill, and whether empty workspaces show
    property string windowManager: "auto"
    property bool wiriColours: false
    property bool workspaceIcons: true
    property bool hideEmptyWorkspaces: false
    // Windows' virtual desktops as the workspaces while no window manager runs
    property bool virtualDesktops: true
    property bool mediaWidget: false
    // The pinned apps in order, each { id: the app's id in Windows, icon: an image's URL, "" for the app's own }
    property var favorites: []
    // How long a notification card stays on the right edge, in milliseconds; 0 shows none
    property int toastTimeout: 6000
    // What the bar's Logitech item shows: icon (the device's kind) or percent (the lowest battery)
    property string logitechDisplay: "percent"

    // The newest version whose guide or notes were seen, and the guide's page to open after YASB restarted
    property int seenVersion: 0
    property string resume: ""
    // The dashboard's small player stays under the top edge
    property bool mediaPinned: false
    // The theme's global shortcuts, as YASB's Hotkey reads them, such as "alt+shift+u"; "" for none. The guide's
    // settings bring these defaults back
    readonly property var hotkeyDefaults: ({
        wallpapersHotkey: "alt+b", sessionHotkey: "alt+shift+u", dashboardHotkey: "",
        wiriWallpapersHotkey: "alt+b", wiriSessionHotkey: "alt+shift+p"
    })
    property string wallpapersHotkey: hotkeyDefaults.wallpapersHotkey
    property string sessionHotkey: hotkeyDefaults.sessionHotkey
    property string dashboardHotkey: hotkeyDefaults.dashboardHotkey
    property string wiriWallpapersHotkey: hotkeyDefaults.wiriWallpapersHotkey
    property string wiriSessionHotkey: hotkeyDefaults.wiriSessionHotkey
    // One-time migration of the old Wiri wallpaper default; later custom choices remain untouched.
    property bool wiriWallpaperShortcutMigrated: true

    // Saved in settings.json; grouped as the guide's settings sections show them
    readonly property list<string> keys: [
        // Weather & time
        "units", "clock",
        // Colours & wallpaper
        "schemeMode", "scheme", "wallpaperSource", "wallpaperFolder", "wallpaperLayout", "wallpaperTransition",
        // Apps & taskbar
        "appBarFavorites", "appBarOpen", "mediaWidget", "hideTaskbar", "favorites",
        // Workspaces
        "windowManager", "wiriColours", "workspaceIcons", "hideEmptyWorkspaces", "virtualDesktops",
        // General
        "toastTimeout", "logitechDisplay", "recorder", "obsPassword",
        // Shortcuts
        "wallpapersHotkey", "sessionHotkey", "dashboardHotkey", "wiriWallpapersHotkey", "wiriSessionHotkey",
        // Remembered, not picked in the guide
        "seenVersion", "resume", "mediaPinned", "wiriWallpaperShortcutMigrated"
    ]

    readonly property bool use24Hour: clock === "auto" ? Qt.locale().timeFormat(Locale.ShortFormat).indexOf("H") >= 0
        : clock === "24h"

    function fullscreen(screenName: string): bool {
        // FrameWallpaperSync lowers the frame without changing QML visibility.
        const origin = FileStore.read(dataFolder.file("fullscreen.txt")).trim()
        if (!origin) return false
        for (const screen of Qt.application.screens) {
            if (screen.name === screenName)
                return origin === screen.virtualX + "," + screen.virtualY
        }
        return false
    }

    // A full save after an incomplete read would shadow the missing settings with defaults on the next start.
    property bool _readFailed: false

    function set(key: string, value: var) {
        this[key] = value
        save(false)
    }

    function save(verify: bool): bool {
        if (_readFailed || file === "")
            return false
        const saved = {}
        for (const name of keys)
            saved[name] = this[name]
        const text = JSON.stringify(saved, null, 2)
        if (!FileStore.write(file, text))
            return false
        if (verify && FileStore.read(file) !== text) {
            _readFailed = true
            console.warn("yasbelestia: Could not verify " + file + ". Settings will not be saved.")
            return false
        }
        return true
    }

    function parse(path: string): var {
        const raw = FileStore.read(path).trim()
        if (path === oldPinFile)
            return raw === "true" || raw === "false" ? { mediaPinned: raw === "true" } : null
        if (path === oldSchemeFile) {
            const parts = raw.split(/\s+/)
            return parts.length === 2 && /^scheme-[\w-]+$/.test(parts[0]) && ["dark", "light"].includes(parts[1])
                ? { scheme: parts[0], schemeMode: parts[1] } : null
        }
        try {
            const values = JSON.parse(raw)
            return values && typeof values === "object" && !Array.isArray(values) ? values : null
        } catch (e) {
            return null
        }
    }

    property Process removeOld: Process {}

    Component.onCompleted: {
        check.run()
        const saved = {}
        const moved = []
        // Newer values win, even if cleanup left an old pin or scheme behind.
        for (const path of [oldSettingsFile, oldFile, oldSchemeFile, oldPinFile, file]) {
            if (!path || !FileStore.exists(path))
                continue
            const values = parse(path)
            if (!values) {
                _readFailed = true
                console.warn("yasbelestia: " + path + " could not be read. Settings will not be saved.")
                continue
            }
            for (const key of keys) {
                if (values[key] === undefined)
                    continue
                if (typeof values[key] === typeof this[key] && Array.isArray(values[key]) === Array.isArray(this[key]))
                    saved[key] = values[key]
                else {
                    _readFailed = true
                    console.warn("yasbelestia: Invalid " + key + " in " + path + ". Settings will not be saved.")
                }
            }
            if (path !== file)
                moved.push(FileStore.resolve(path))
        }
        const migrateWallpaperKey = saved.wiriWallpaperShortcutMigrated !== true
            && saved.wiriWallpapersHotkey === "alt+shift+b"
        if (migrateWallpaperKey)
            saved.wiriWallpapersHotkey = hotkeyDefaults.wiriWallpapersHotkey
        saved.wiriWallpaperShortcutMigrated = true
        for (const key of keys) {
            if (saved[key] !== undefined)
                this[key] = saved[key]
        }
        if (moved.length > 0 || migrateWallpaperKey) {
            if (!save(true) || moved.length === 0)
                return
            removeOld.command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", "Remove-Item -LiteralPath "
                + moved.map(path => `'${path.replace(/'/g, "''")}'`).join(", ") + " -ErrorAction SilentlyContinue; exit 0"]
            removeOld.run()
        }
    }
}
