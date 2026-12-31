import QtQuick
import Yasb
import Yasb.Bar
import "../FrameWelcome"
import "../Shared"

// Keeps the theme in the wallpaper's colours, like Caelestia's dynamic scheme: wallpaper-watch.ps1 reports Windows'
// wallpaper as soon as it changes, and this runs matugen/apply.ps1 then; for a Wallpaper Engine wallpaper on the main
// screen, on its project's preview, read from Engine's config.json. The script runs matugen with the scheme and mode picked in the guide's settings (kept by ThemeSettings),
// which writes themes/matugen.qml and recolours tacky-borders.
// It takes no room on the bar.
Item {
    id: sync

    required property BarBase bar
    // On every screen's bar, but only the main screen's runs matugen
    readonly property bool primary: Qt.application.screens.length > 0 && Qt.application.screens[0].name === bar.screenName

    property string script: decodeURIComponent(Qt.resolvedUrl("../../matugen/apply.ps1").toString().replace("file:///", ""))

    implicitWidth: 0
    implicitHeight: 0

    // wallpaper-watch.ps1 writes the wallpaper here as soon as it changes, from a process of its own that outlives YASB
    // to give the taskbar back (FrameWelcome's taskbar.ps1); it also keeps the taskbar hidden while that's picked
    readonly property string wallpaperFile: WallpaperColours.wallpaperFile

    Process {
        id: watch

        command: ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
            decodeURIComponent(Qt.resolvedUrl("wallpaper-watch.ps1").toString().replace("file:///", "")),
            "-Out", sync.wallpaperFile, "-State", ThemeSettings.dataFolder.file("taskbar.json")]
        onFailed: console.warn("The wallpaper watch didn't start:", error)
    }

    // shortcut: reads the file every 2 seconds, as YASB has no file watch; a few bytes, on the main screen's bar only
    Timer {
        interval: 2000
        repeat: true
        running: sync.primary
        triggeredOnStart: true
        onTriggered: WallpaperColours.sync(sync.script)
    }

    Component.onCompleted: {
        if (primary)
            watch.run()
    }

    // The workspace stream can connect after the first palette was generated.
    // Reuse that palette on connect or manager switch, without rerunning matugen.
    Process {
        id: borderSync
        command: ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
            decodeURIComponent(Qt.resolvedUrl("../../matugen/leopard-colours.ps1").toString().replace("file:///", "")),
            "-Cli", WindowManagerStore.leopardCli]
        onFailed: console.warn("LeopardWM border sync failed:", error)
    }

    Timer {
        interval: 250
        running: sync.primary && !!WindowManagerStore.leopardCli && !WallpaperColours.running
        onTriggered: borderSync.run()
    }
}
