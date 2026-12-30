pragma Singleton
import QtQuick
import Yasb
import "../FrameWelcome"
import "Wiri" as Wiri
import "LeopardWM" as Leopard

QtObject {
    id: root
    readonly property GlazewmTiling glaze: GlazewmTiling {}
    readonly property var tools: ThemeSettings.check.data?.leopardwm !== undefined ? ThemeSettings.check.data : discovery.data?.installed
    readonly property bool glazeInstalled: !!tools?.glazewm
    readonly property bool wiriInstalled: !!tools?.wiri
    readonly property bool leopardInstalled: !!tools?.leopardwm
    readonly property bool glazeConnected: glaze.connected
    readonly property bool wiriConnected: Wiri.WiriStore.connected
    readonly property bool leopardConnected: Leopard.LeopardStore.connected
    readonly property bool disconnected: !glazeConnected && !wiriConnected && !leopardConnected
    // Populate the switch menu even if setup times out while GlazeWM is connected.
    // A closed stream triggers discovery again, including after an external switch.
    readonly property Process discovery: Process {
        command: ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
            decodeURIComponent(Qt.resolvedUrl("../FrameWelcome/setup-check.ps1").toString().replace("file:///", "")),
            "-RunningManagers"]
        format: "json"
        // Cold Windows PowerShell startup alone can take longer than the retry interval.
        timeout: 30000
        interval: 5000
        active: root.tools?.leopardwm === undefined || (root.disconnected && (root.wiriInstalled || root.leopardInstalled))
        onFinished: {
            if (!root.disconnected) return
            if (data?.wiri && data.installed?.wiri && !Wiri.WiriStore.stream.running)
                Wiri.WiriStore.stream.run()
            if (data?.leopardwm && data.installed?.leopardwm)
                Leopard.LeopardStore.subscribe(data.installed.leopardCli)
        }
    }
    // Keep the last connected manager as the restart target during a reconnect.
    property string lastConnected: ""
    onActiveBackendChanged: {
        if (activeBackend !== "windows") lastConnected = activeBackend
    }
    readonly property string selected: {
        if (["glazewm", "wiri", "leopardwm"].includes(ThemeSettings.windowManager))
            return ThemeSettings.windowManager
        if (glazeConnected) return "glazewm"
        if (wiriConnected) return "wiri"
        if (leopardConnected) return "leopardwm"
        if (lastConnected === "wiri" && wiriInstalled) return "wiri"
        if (lastConnected === "leopardwm" && leopardInstalled) return "leopardwm"
        if (lastConnected === "glazewm" && glazeInstalled) return "glazewm"
        if (glazeInstalled) return "glazewm"
        if (wiriInstalled) return "wiri"
        return leopardInstalled ? "leopardwm" : "glazewm"
    }
    readonly property string activeBackend: selected === "wiri" && wiriConnected ? "wiri"
        : selected === "leopardwm" && leopardConnected ? "leopardwm"
        : selected === "glazewm" && glazeConnected ? "glazewm" : "windows"
    readonly property bool otherRunning: (selected !== "glazewm" && glazeConnected)
        || (selected !== "wiri" && wiriConnected) || (selected !== "leopardwm" && leopardConnected)
    readonly property bool overviewOpen: activeBackend === "wiri" && Wiri.WiriStore.overviewOpen
    readonly property string statusText: activeBackend === "wiri" ? "Wiri"
        : activeBackend === "leopardwm" ? "LeopardWM"
        : activeBackend === "glazewm" ? "GlazeWM" : qsTr("No tiling")
    readonly property string wiriConfigPath: FileStore.resolve(Wiri.WiriStore.configPath
        || Environment.value("WIRI_CONFIG") || Environment.value("NIRI_CONFIG") || "%APPDATA%/wiri/config.kdl")
    readonly property string leopardCli: activeBackend === "leopardwm" ? Leopard.LeopardStore.cli : ""
    readonly property var colourArgs: ["-WiriMode", ThemeSettings.wiriColours ? "on" : "off", "-WiriConfig", wiriConfigPath]
        .concat(leopardCli ? ["-LeopardCli", leopardCli] : [])
    // LeopardWM leaves Alt+B free but uses Alt+Shift+U to move a window to the next workspace.
    readonly property string wallpapersHotkeySetting: selected === "wiri" ? "wiriWallpapersHotkey" : "wallpapersHotkey"
    readonly property string sessionHotkeySetting: selected === "glazewm" ? "sessionHotkey" : "wiriSessionHotkey"
    readonly property string wallpapersHotkey: ThemeSettings[wallpapersHotkeySetting]
    readonly property string sessionHotkey: ThemeSettings[sessionHotkeySetting]
}
