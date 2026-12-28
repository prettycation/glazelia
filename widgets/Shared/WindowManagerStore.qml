pragma Singleton
import QtQuick
import Yasb
import "../FrameWelcome"
import "Wiri" as Wiri

QtObject {
    id: root
    readonly property GlazewmTiling glaze: GlazewmTiling {}
    readonly property bool glazeInstalled: !!ThemeSettings.check.data?.glazewm
    readonly property bool wiriInstalled: !!ThemeSettings.check.data?.wiri
    readonly property bool glazeConnected: glaze.connected
    readonly property bool wiriConnected: Wiri.WiriStore.connected
    // Keep the last connected manager as the restart target when both are installed.
    property string lastConnected: ""
    onActiveBackendChanged: {
        if (activeBackend !== "windows") lastConnected = activeBackend
    }
    readonly property string selected: {
        if (ThemeSettings.windowManager === "wiri" || ThemeSettings.windowManager === "glazewm")
            return ThemeSettings.windowManager
        if (glazeConnected) return "glazewm"
        if (wiriConnected) return "wiri"
        if (lastConnected === "wiri" && wiriInstalled) return "wiri"
        if (lastConnected === "glazewm" && glazeInstalled) return "glazewm"
        return wiriInstalled && !glazeInstalled ? "wiri" : "glazewm"
    }
    readonly property string activeBackend: selected === "wiri" && wiriConnected ? "wiri"
        : selected === "glazewm" && glazeConnected ? "glazewm" : "windows"
    readonly property bool otherRunning: selected === "wiri" ? glazeConnected : wiriConnected
    readonly property bool overviewOpen: activeBackend === "wiri" && Wiri.WiriStore.overviewOpen
    readonly property string statusText: activeBackend === "wiri" ? "Wiri"
        : activeBackend === "glazewm" ? "GlazeWM" : qsTr("No tiling")
    readonly property string wiriConfigPath: FileStore.resolve(Wiri.WiriStore.configPath
        || Environment.value("WIRI_CONFIG") || Environment.value("NIRI_CONFIG") || "%APPDATA%/wiri/config.kdl")
    readonly property var colourArgs: ["-WiriMode", ThemeSettings.wiriColours ? "on" : "off", "-WiriConfig", wiriConfigPath]
    readonly property string wallpapersHotkey: selected === "wiri" ? ThemeSettings.wiriWallpapersHotkey : ThemeSettings.wallpapersHotkey
    readonly property string sessionHotkey: selected === "wiri" ? ThemeSettings.wiriSessionHotkey : ThemeSettings.sessionHotkey
}
