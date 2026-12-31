pragma Singleton

import QtQuick
import Yasb
import "../FrameWelcome"

// The watcher, guide and picker write the same theme and border files. Run only one matugen at a time.
QtObject {
    id: colours

    readonly property string wallpaperFile: ThemeSettings.dataFolder.file("wallpaper.txt")
    property string wallpaper: ""

    // What Wallpaper Engine shows on each screen, from its config.json; FrameWallpapers' `engine` is the same folder
    readonly property string engineConfig: ThemeSettings.engine + "/config.json"
    readonly property string engineFile: ThemeSettings.dataFolder.file("engine-state.txt")
    property string engineStamp: ""
    property string engineWallpapers: ""

    function engineShown(): string {
        const stamp = ThemeSettings.engine ? FileStore.read(engineFile).trim() : ""
        if (stamp === engineStamp)
            return engineWallpapers
        if (!stamp) {
            engineStamp = ""
            return ""
        }
        try {
            const config = JSON.parse(FileStore.read(engineConfig))
            engineStamp = stamp
            for (const key in config) {
                const chosen = config[key]?.general?.wallpaperconfig?.selectedwallpapers
                if (chosen)
                    return JSON.stringify(chosen)
            }
        } catch (error) { return engineWallpapers }
        return ""
    }

    // The preview picture of the Wallpaper Engine project on the main screen (Monitor0, as FrameWallpapers numbers
    // them), or "" when Engine shows nothing there
    function enginePreview(shown: string): string {
        try {
            const file = JSON.parse(shown || "{}").Monitor0?.file?.replace(/\\/g, "/")
            if (!file)
                return ""
            const folder = file.substring(0, file.lastIndexOf("/"))
            const project = JSON.parse(FileStore.read(folder + "/project.json") || "{}")
            const preview = folder + "/" + (project.preview || "preview.jpg")
            return FileStore.exists(preview) ? preview : ""
        } catch (error) {}
        return ""
    }

    // Manual scheme changes read the current source too, even between watcher polls.
    function sync(script: string, manual = false) {
        const path = FileStore.read(wallpaperFile).trim()
        const shown = engineShown()
        const engineChanged = shown !== engineWallpapers
        if (!manual && !engineChanged && (!path || path === wallpaper))
            return
        engineWallpapers = shown
        if (path)
            wallpaper = path

        // Engine's override can create a new Windows image every few seconds for the same project.
        // Only changes in Engine's selection should recolour from its preview.
        const preview = enginePreview(shown)
        if (!manual && !engineChanged && (preview || /WallpaperEngine/i.test(path)))
            return
        request(script, preview ? ["-Image", preview] : path ? ["-PrimaryWallpaper", path] : [])
    }

    readonly property bool running: generate.running
    property var current: null
    property var pending: null
    property bool retrying: false

    function request(script: string, source: var) {
        const command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script,
            "-Scheme", ThemeSettings.scheme, "-Mode", ThemeSettings.schemeMode, ...WindowManagerStore.colourArgs, ...source]
        // Returning to the in-flight selection cancels any intermediate change.
        retry.stop()
        pending = current && JSON.stringify(current) === JSON.stringify(command) ? null : command
        drain()
    }

    function drain(again = false) {
        if (!pending || current || generate.running)
            return
        current = pending
        pending = null
        retrying = again
        generate.command = current
        generate.run()
    }

    function complete(success: bool) {
        // Retry a transient failure once after a delay. A newer selection always takes precedence.
        if (!success && !pending && !retrying) {
            pending = current
            retry.restart()
        } else if (pending) {
            Qt.callLater(colours.drain)
        }
        current = null
    }

    readonly property Timer retry: Timer {
        interval: 2000
        onTriggered: colours.drain(true)
    }

    readonly property Process generate: Process {
        onFinished: colours.complete(true)
        onFailed: error => {
            console.warn("matugen failed:", error)
            colours.complete(false)
        }
    }
}
