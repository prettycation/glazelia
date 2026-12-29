pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import QtQuick.Shapes
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes
import "../../layouts"
import "../FrameWelcome"
import "../Shared"
import "../FrameDashboard" as Dashboard

// Caelestia's utilities: a control centre like Windows' quick settings (tiles and the battery), the power
// mode and a Pomodoro timer in a panel that grows out of the lower end of a side bar while the
// pointer rests there. Tiles and sliders a PC can't use, such as Wi-Fi without an adapter, hide.
Item {
    id: utilities

    required property BarBase bar
    readonly property Theme theme: bar.theme

    // Length of the stretch at the bar's end that opens the panel, in pixels
    property int hoverLength: 160
    property int toggleSize: 48
    // Which recorder the record toggle drives: nvidia (Alt+F9), obs (through OBS's WebSocket server, which has to be
    // on in Tools > WebSocket Server Settings) or windows (Xbox Game Bar, Win+Alt+R)
    property string recorder: ThemeSettings.recorder
    // The password of OBS's WebSocket server; "" when its authentication is off. Set in the welcome guide's settings,
    // which keep it out of the theme's files
    property string obsPassword: ThemeSettings.obsPassword
    // Whether a recording was started from here; the recorders don't report it, so it can drift if one is
    // started or stopped elsewhere
    property bool recording: false
    property color cardColor: theme.colors.card
    property color offColor: theme.colors.control
    property color onColor: theme.colors.accent
    property color textColor: theme.colors.text
    property color secondaryColor: theme.colors.textSecondary
    property color textOnAccentColor: theme.colors.textOnAccent
    property font font
    font.family: theme.popup.font.family
    font.pixelSize: 12
    property font iconFont
    iconFont.family: theme.popup.iconFont.family
    iconFont.pixelSize: 18

    // The bar hides widgets with no size, so the panel takes the hover stretch; nothing is drawn there
    implicitWidth: bar.width
    implicitHeight: hoverLength

    Component.onDestruction: drawer.hide()

    HoverHandler {
        id: zoneHover

        onHoveredChanged: {
            if (hovered)
                drawer.open(false)
        }
    }

    readonly property WifiNetworks wifi: WifiStore.wifi

    WifiDemand { active: drawer.visible }

    BluetoothMonitor {
        id: bluetooth
    }

    AudioInput {
        id: microphone
    }

    DoNotDisturb {
        id: dnd
    }

    BatteryMonitor {
        id: battery
    }

    // Read only while the panel is open: the battery's last hours and the apps that drew on it, and the Recycle Bin
    Loader {
        id: batteryHistory

        active: drawer.visible && battery.available
        sourceComponent: BatteryHistory {}
    }

    Loader {
        id: bin

        active: drawer.visible
        sourceComponent: RecycleBin {}
    }

    WindowsTheme {
        id: windowsTheme
    }

    NetworkConnections {
        id: network
    }

    // When a VPN or Ethernet is primary, use the connected row from the drawer's existing Wi-Fi scan.
    readonly property string primaryWifiSsid: network.primary?.kind === "wifi" ? network.primary.ssid || "" : ""

    Instantiator {
        id: wifiRows

        active: drawer.visible && wifi.enabled && !utilities.primaryWifiSsid
        model: wifi.networks
        delegate: QtObject {
            required property bool connected
            required property string ssid
        }
    }

    readonly property string wifiStatus: {
        if (!wifi.enabled)
            return qsTr("Off")
        if (primaryWifiSsid)
            return primaryWifiSsid
        for (let i = 0; i < wifiRows.count; ++i) {
            const row = wifiRows.objectAt(i)
            if (row?.connected)
                return row.ssid || qsTr("Connected")
        }
        if (network.primary?.kind === "wifi")
            return network.primary.name || qsTr("Connected")
        if (wifi.connecting)
            return qsTr("Connecting…")
        if (wifi.scanning)
            return qsTr("Scanning…")
        if (wifi.error === "accessDenied" || wifi.error === "scanFailed")
            return qsTr("Status unknown")
        return qsTr("Not connected")
    }

    // The Pomodoro timer reads these from the first widget attached to it
    QtObject {
        id: pomodoro

        property QtObject settings: QtObject {
            // Minutes of each part, and focus sessions before a long break
            property int focusMinutes: 25
            property int shortBreakMinutes: 5
            property int longBreakMinutes: 15
            property int sessionsBeforeLongBreak: 4
            property bool autoStartBreaks: true
            property bool autoStartFocus: false
            // When a part ends: a notification (shown by FrameToasts) and YASB's sound
            property bool toast: true
            property bool sound: true
            property url soundFile
        }

        Component.onCompleted: PomodoroTimer.attach(pomodoro)
        Component.onDestruction: PomodoroTimer.detach(pomodoro)
    }

    function clock(seconds: int): string {
        return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`
    }

    Process {
        id: settings

        command: ["explorer.exe", "ms-settings:"]
    }

    // YASB discovers available versions; the local inventory establishes ownership and Scoop elevation.
    readonly property string updateScript: FileStore.resolve(Qt.resolvedUrl("updates.ps1").toString())
    readonly property var scriptCommand: ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", updateScript]
    readonly property var inventory: inventoryCheck.error || inventoryCheck.exitCode !== 0 || inventoryCheck.running ? null : inventoryCheck.data
    readonly property var packageUpdates: inventory ? updates.updates.filter(update => managedUpdate(update)) : []
    property real lastInventoryCheck: 0

    function nameKey(value: string): string {
        return value.toLowerCase().replace(/[^a-z0-9\u0080-\uffff]/g, "")
    }

    function managedUpdate(update: var): bool {
        if (!inventory)
            return false
        if (update.source === "scoop")
            return inventory.scoop.filter(app => app.id.toLowerCase() === update.id.toLowerCase()).length === 1
                && inventory.scoop.some(app => app.id.toLowerCase() === update.id.toLowerCase() && app.known && !app.held)
        if (update.source !== "winget" || inventory.trackingError || inventory.scoopOwnershipIncomplete)
            return false
        if (!inventory.tracked.some(app => app.id.toLowerCase() === update.id.toLowerCase()
                && app.version === update.installedVersion))
            return false
        const keys = [update.id, update.id.split(".").pop(), update.name].map(nameKey)
        return !inventory.scoop.some(app => app.aliases.some(alias => {
            const key = nameKey(alias)
            return key !== "" && keys.includes(key)
        }))
    }

    function installPackages(packages: var) {
        if (packageInstaller.running || inventoryCheck.running || updates.checking || !inventory)
            return
        // ASCII-escaped JSON keeps the argument independent of the console code page.
        const json = JSON.stringify(packages).replace(/[^\x00-\x7f]/g,
            char => "\\u" + char.charCodeAt(0).toString(16).padStart(4, "0"))
        packageInstaller.selection = Qt.btoa(json)
        packageInstaller.run()
    }

    AvailableUpdates {
        id: updates
        windowsUpdate: false
        onUpdatesChanged: {
            if (!checking && checked.getTime() > utilities.lastInventoryCheck) {
                utilities.lastInventoryCheck = checked.getTime()
                inventoryCheck.run()
            }
        }
    }

    Process {
        id: inventoryCheck
        command: [...utilities.scriptCommand, "-Mode", "Inventory"]
        format: "json"
        interval: 14400000
        timeout: 120000
    }

    Process {
        id: packageInstaller
        property string selection: ""
        command: [...utilities.scriptCommand, "-Mode", "Install", "-Packages", selection]
        onFinished: {
            updates.check("")
            inventoryCheck.run()
        }
        onFailed: {
            updates.check("")
            inventoryCheck.run()
        }
    }

    // Only the fork's default branch can advertise a theme update.
    readonly property bool themeUpdate: !themeCheck.error && themeCheck.exitCode === 0 && themeCheck.data?.available === true

    Process {
        id: themeCheck
        command: [...utilities.scriptCommand, "-Mode", "Theme"]
        format: "json"
        interval: 21600000
        timeout: 45000
    }

    // The external repository installer confirms, backs up the config, and restarts YASB.
    Process {
        id: themeUpdater
        command: ["cmd.exe", "/k", "yasbc addons install https://github.com/prettycation/glazelia"]
    }

    // Windows' Snipping Tool, in its capture overlay, as Win+Shift+S
    Process {
        id: snip
        command: ["explorer.exe", "ms-screenclip:"]
    }

    // Keeps the PC and screen awake while it runs: a hidden PowerShell holding SetThreadExecutionState
    Process {
        id: awake

        command: ["powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-EncodedCommand",
            "JABrACAAPQAgAEEAZABkAC0AVAB5AHAAZQAgAC0ATQBlAG0AYgBlAHIARABlAGYAaQBuAGkAdABpAG8AbgAgACcAWwBEAGwAbABJAG0AcABvAHIAdAAoACIAdQBzAGUAcgAzADIALgBkAGwAbAAiACkAXQAgAHAAdQBiAGwAaQBjACAAcwB0AGEAdABpAGMAIABlAHgAdABlAHIAbgAgAHYAbwBpAGQAIABrAGUAeQBiAGQAXwBlAHYAZQBuAHQAKABiAHkAdABlACAAdgAsACAAYgB5AHQAZQAgAHMALAAgAHUAaQBuAHQAIABmACwAIABTAHkAcwB0AGUAbQAuAFUASQBuAHQAUAB0AHIAIABlACkAOwAgAFsARABsAGwASQBtAHAAbwByAHQAKAAiAGsAZQByAG4AZQBsADMAMgAuAGQAbABsACIAKQBdACAAcAB1AGIAbABpAGMAIABzAHQAYQB0AGkAYwAgAGUAeAB0AGUAcgBuACAAdQBpAG4AdAAgAFMAZQB0AFQAaAByAGUAYQBkAEUAeABlAGMAdQB0AGkAbwBuAFMAdABhAHQAZQAoAHUAaQBuAHQAIABmACkAOwAnACAALQBOAGEAbQBlACAASwAgAC0ATgBhAG0AZQBzAHAAYQBjAGUAIABZACAALQBQAGEAcwBzAFQAaAByAHUAOwAgAHcAaABpAGwAZQAgACgAJAB0AHIAdQBlACkAIAB7ACAAWwB2AG8AaQBkAF0AJABrADoAOgBTAGUAdABUAGgAcgBlAGEAZABFAHgAZQBjAHUAdABpAG8AbgBTAHQAYQB0AGUAKAAwAHgAOAAwADAAMAAwADAAMAAzACkAOwAgAFMAdABhAHIAdAAtAFMAbABlAGUAcAAgAC0AUwBlAGMAbwBuAGQAcwAgADMAMAAgAH0A"]
    }

    // OBS reports whether it records, so with it the toggle shows the real state
    Loader {
        id: obs

        active: utilities.recorder === "obs"
        sourceComponent: ObsStudio {
            password: utilities.obsPassword
        }
    }

    // Presses the recorder's start/stop shortcut: Alt+F9 for NVIDIA, Win+Alt+R for the Xbox Game Bar
    Process {
        id: recordKeys

        command: ["powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-EncodedCommand",
            utilities.recorder === "nvidia" ? "JABrACAAPQAgAEEAZABkAC0AVAB5AHAAZQAgAC0ATQBlAG0AYgBlAHIARABlAGYAaQBuAGkAdABpAG8AbgAgACcAWwBEAGwAbABJAG0AcABvAHIAdAAoACIAdQBzAGUAcgAzADIALgBkAGwAbAAiACkAXQAgAHAAdQBiAGwAaQBjACAAcwB0AGEAdABpAGMAIABlAHgAdABlAHIAbgAgAHYAbwBpAGQAIABrAGUAeQBiAGQAXwBlAHYAZQBuAHQAKABiAHkAdABlACAAdgAsACAAYgB5AHQAZQAgAHMALAAgAHUAaQBuAHQAIABmACwAIABTAHkAcwB0AGUAbQAuAFUASQBuAHQAUAB0AHIAIABlACkAOwAgAFsARABsAGwASQBtAHAAbwByAHQAKAAiAGsAZQByAG4AZQBsADMAMgAuAGQAbABsACIAKQBdACAAcAB1AGIAbABpAGMAIABzAHQAYQB0AGkAYwAgAGUAeAB0AGUAcgBuACAAdQBpAG4AdAAgAFMAZQB0AFQAaAByAGUAYQBkAEUAeABlAGMAdQB0AGkAbwBuAFMAdABhAHQAZQAoAHUAaQBuAHQAIABmACkAOwAnACAALQBOAGEAbQBlACAASwAgAC0ATgBhAG0AZQBzAHAAYQBjAGUAIABZACAALQBQAGEAcwBzAFQAaAByAHUAOwAgACQAawA6ADoAawBlAHkAYgBkAF8AZQB2AGUAbgB0ACgAMQA4ACwAIAAwACwAIAAwACwAIABbAFUASQBuAHQAUAB0AHIAXQA6ADoAWgBlAHIAbwApADsAIAAkAGsAOgA6AGsAZQB5AGIAZABfAGUAdgBlAG4AdAAoADEAMgAwACwAIAAwACwAIAAwACwAIABbAFUASQBuAHQAUAB0AHIAXQA6ADoAWgBlAHIAbwApADsAIABTAHQAYQByAHQALQBTAGwAZQBlAHAAIAAtAE0AaQBsAGwAaQBzAGUAYwBvAG4AZABzACAANgAwADsAIAAkAGsAOgA6AGsAZQB5AGIAZABfAGUAdgBlAG4AdAAoADEAMgAwACwAIAAwACwAIAAyACwAIABbAFUASQBuAHQAUAB0AHIAXQA6ADoAWgBlAHIAbwApADsAIAAkAGsAOgA6AGsAZQB5AGIAZABfAGUAdgBlAG4AdAAoADEAOAAsACAAMAAsACAAMgAsACAAWwBVAEkAbgB0AFAAdAByAF0AOgA6AFoAZQByAG8AKQA7AA=="
                : "JABrACAAPQAgAEEAZABkAC0AVAB5AHAAZQAgAC0ATQBlAG0AYgBlAHIARABlAGYAaQBuAGkAdABpAG8AbgAgACcAWwBEAGwAbABJAG0AcABvAHIAdAAoACIAdQBzAGUAcgAzADIALgBkAGwAbAAiACkAXQAgAHAAdQBiAGwAaQBjACAAcwB0AGEAdABpAGMAIABlAHgAdABlAHIAbgAgAHYAbwBpAGQAIABrAGUAeQBiAGQAXwBlAHYAZQBuAHQAKABiAHkAdABlACAAdgAsACAAYgB5AHQAZQAgAHMALAAgAHUAaQBuAHQAIABmACwAIABTAHkAcwB0AGUAbQAuAFUASQBuAHQAUAB0AHIAIABlACkAOwAgAFsARABsAGwASQBtAHAAbwByAHQAKAAiAGsAZQByAG4AZQBsADMAMgAuAGQAbABsACIAKQBdACAAcAB1AGIAbABpAGMAIABzAHQAYQB0AGkAYwAgAGUAeAB0AGUAcgBuACAAdQBpAG4AdAAgAFMAZQB0AFQAaAByAGUAYQBkAEUAeABlAGMAdQB0AGkAbwBuAFMAdABhAHQAZQAoAHUAaQBuAHQAIABmACkAOwAnACAALQBOAGEAbQBlACAASwAgAC0ATgBhAG0AZQBzAHAAYQBjAGUAIABZACAALQBQAGEAcwBzAFQAaAByAHUAOwAgACQAawA6ADoAawBlAHkAYgBkAF8AZQB2AGUAbgB0ACgAOQAxACwAIAAwACwAIAAwACwAIABbAFUASQBuAHQAUAB0AHIAXQA6ADoAWgBlAHIAbwApADsAIAAkAGsAOgA6AGsAZQB5AGIAZABfAGUAdgBlAG4AdAAoADEAOAAsACAAMAAsACAAMAAsACAAWwBVAEkAbgB0AFAAdAByAF0AOgA6AFoAZQByAG8AKQA7ACAAJABrADoAOgBrAGUAeQBiAGQAXwBlAHYAZQBuAHQAKAA4ADIALAAgADAALAAgADAALAAgAFsAVQBJAG4AdABQAHQAcgBdADoAOgBaAGUAcgBvACkAOwAgAFMAdABhAHIAdAAtAFMAbABlAGUAcAAgAC0ATQBpAGwAbABpAHMAZQBjAG8AbgBkAHMAIAA2ADAAOwAgACQAawA6ADoAawBlAHkAYgBkAF8AZQB2AGUAbgB0ACgAOAAyACwAIAAwACwAIAAyACwAIABbAFUASQBuAHQAUAB0AHIAXQA6ADoAWgBlAHIAbwApADsAIAAkAGsAOgA6AGsAZQB5AGIAZABfAGUAdgBlAG4AdAAoADEAOAAsACAAMAAsACAAMgAsACAAWwBVAEkAbgB0AFAAdAByAF0AOgA6AFoAZQByAG8AKQA7ACAAJABrADoAOgBrAGUAeQBiAGQAXwBlAHYAZQBuAHQAKAA5ADEALAAgADAALAAgADIALAAgAFsAVQBJAG4AdABQAHQAcgBdADoAOgBaAGUAcgBvACkAOwA="]
    }

    component Label: Text {
        color: utilities.textColor
        font.family: utilities.font.family
        font.pixelSize: utilities.font.pixelSize
    }

    // An update in the updates card: its source's glyph, its name and versions, a cross to skip this version and a
    // button to update it
    component UpdateRow: RowLayout {
        id: row

        required property string glyph
        required property string name
        property string detail
        property string action: qsTr("Update")
        property bool skippable: false

        signal install
        signal skip

        Layout.fillWidth: true
        spacing: 10

        Text {
            text: row.glyph
            color: utilities.secondaryColor
            font.family: utilities.iconFont.family
            font.pixelSize: 18
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Label {
                Layout.fillWidth: true
                text: row.name
                textFormat: Text.PlainText
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: text !== ""
                text: row.detail
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: utilities.secondaryColor
                font.pixelSize: 10
            }
        }
        Text {
            visible: row.skippable
            text: "close"
            color: skipHover.hovered ? utilities.textColor : utilities.secondaryColor
            font.family: utilities.iconFont.family
            font.pixelSize: 16
            Accessible.role: Accessible.Button
            Accessible.name: qsTr("Skip %1").arg(row.name)
            QQC.ToolTip.visible: skipHover.hovered
            QQC.ToolTip.delay: 500
            QQC.ToolTip.text: qsTr("Skip this version")

            HoverHandler {
                id: skipHover

                cursorShape: Qt.PointingHandCursor
            }
            TapHandler {
                onTapped: row.skip()
            }
        }
        Rectangle {
            implicitWidth: actionLabel.implicitWidth + 20
            implicitHeight: 26
            radius: 13
            color: actionHover.hovered ? Qt.lighter(utilities.onColor, 1.1) : utilities.onColor
            Accessible.role: Accessible.Button
            Accessible.name: `${row.action} ${row.name}`

            Label {
                id: actionLabel

                anchors.centerIn: parent
                text: row.action
                color: utilities.textOnAccentColor
                font.pixelSize: 11
                font.weight: 600
            }
            HoverHandler {
                id: actionHover

                cursorShape: Qt.PointingHandCursor
            }
            TapHandler {
                onTapped: row.install()
            }
        }
    }

    // A round button, filled with the accent while on
    component Toggle: Rectangle {
        id: toggle

        required property string glyph
        required property string name
        property bool on: false

        signal clicked

        implicitWidth: utilities.toggleSize
        implicitHeight: utilities.toggleSize
        radius: on ? width / 2 : 14
        color: on ? utilities.onColor : hover.hovered ? utilities.theme.colors.controlHover : utilities.offColor
        Accessible.role: Accessible.CheckBox
        Accessible.name: name
        Accessible.checked: on

        Behavior on radius {
            NumberAnimation { duration: 250; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] }
        }
        Behavior on color {
            ColorAnimation { duration: 150 }
        }

        Text {
            anchors.centerIn: parent
            text: toggle.glyph
            color: toggle.on ? utilities.textOnAccentColor : utilities.textColor
            font.family: utilities.iconFont.family
            font.pixelSize: utilities.iconFont.pixelSize
        }

        HoverHandler {
            id: hover

            cursorShape: Qt.PointingHandCursor
        }

        QQC.ToolTip {
            parent: toggle
            popupType: QQC.Popup.Window
            visible: hover.hovered
            delay: 600
            text: toggle.name
        }

        TapHandler {
            onTapped: toggle.clicked()
        }
    }

    // A tile of the control centre, as in Windows' quick settings: a button filled with the accent while on, and its
    // name and state under it
    component Tile: ColumnLayout {
        id: tile

        required property string glyph
        required property string name
        property string status: ""
        property bool on: false
        signal clicked

        // Its place among the shown tiles, row by row, pages of tilePages.perPage
        readonly property int order: {
            let n = 0
            for (const other of parent?.children ?? []) {
                if (other === tile)
                    break
                if (other.visible)
                    n++
            }
            return n
        }
        readonly property int slot: order % tilePages.perPage

        x: Math.floor(order / tilePages.perPage) * tilePages.pageWidth
            + slot % tilePages.columns * (tilePages.cellWidth + tilePages.spacing)
        y: Math.floor(slot / tilePages.columns) * (tilePages.rowHeight + tilePages.spacing)
        width: tilePages.cellWidth
        spacing: 4

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 42
            radius: 12
            color: tile.on ? (tileHover.hovered ? Qt.lighter(utilities.onColor, 1.1) : utilities.onColor)
                : tileHover.hovered ? utilities.theme.colors.controlHover : utilities.offColor
            scale: tileTap.pressed ? 0.95 : 1
            Accessible.role: Accessible.CheckBox
            Accessible.name: tile.name
            Accessible.checked: tile.on

            Behavior on color {
                ColorAnimation { duration: 150 }
            }
            Behavior on scale {
                NumberAnimation { duration: 120 }
            }

            Text {
                anchors.centerIn: parent
                text: tile.glyph
                color: tile.on ? utilities.textOnAccentColor : utilities.textColor
                font.family: utilities.iconFont.family
                font.pixelSize: 20
            }
            HoverHandler {
                id: tileHover
                cursorShape: Qt.PointingHandCursor
            }
            TapHandler {
                id: tileTap
                onTapped: tile.clicked()
            }
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: tile.name
            elide: Text.ElideRight
            font.pixelSize: 11
        }
        Label {
            Layout.fillWidth: true
            Layout.topMargin: -3
            horizontalAlignment: Text.AlignHCenter
            // A blank line without one, so every tile is as tall and the rows line up
            text: tile.status || " "
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: utilities.secondaryColor
            font.pixelSize: 10
        }
    }

    FrameDrawer {
        id: drawer

        bar: utilities.bar
        align: "end"
        // Runs into the bottom bar, so it grows out of the corner rather than floating above it
        flushEnd: utilities.bar.frameWidth ?? 10
        keepOpen: zoneHover.hovered
        title: "Frame Utilities"

        ColumnLayout {
            spacing: 10

            // The control centre, as Windows' quick settings
            Rectangle {
                Layout.fillWidth: true
                implicitWidth: 360
                implicitHeight: controlColumn.implicitHeight + 28
                radius: 18
                color: utilities.cardColor

                ColumnLayout {
                    id: controlColumn

                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 14

                    // The tiles, four by two a page; the wheel, a drag or the dots below turn the pages. Hidden tiles
                    // leave no gap: each takes the next place (Tile.order)
                    Item {
                        id: tilePages

                        readonly property int columns: 4
                        readonly property int perPage: 8
                        readonly property real spacing: 8
                        readonly property real cellWidth: (width - (columns - 1) * spacing) / columns
                        readonly property real pageWidth: width + 2 * spacing
                        readonly property real rowHeight: tileStrip.children[0]?.implicitHeight ?? 70
                        readonly property int shown: {
                            let n = 0
                            for (const t of tileStrip.children)
                                if (t.visible)
                                    n++
                            return n
                        }
                        readonly property int pages: Math.max(1, Math.ceil(shown / perPage))
                        property int page: 0
                        readonly property int current: Math.min(page, pages - 1)
                        property real wheel: 0

                        function turn(by: int) {
                            page = Math.max(0, Math.min(pages - 1, current + by))
                        }

                        Layout.fillWidth: true
                        implicitHeight: 2 * rowHeight + spacing
                        clip: true

                        Item {
                            id: tileStrip

                            height: parent.height
                            x: -tilePages.current * tilePages.pageWidth + (pageDrag.active ? pageDrag.translation.x : 0)

                            Behavior on x {
                                enabled: !pageDrag.active
                                NumberAnimation { duration: 260; easing.type: Easing.OutCubic }
                            }

                            Tile {
                                visible: wifi.available
                                glyph: wifi.enabled ? "wifi" : "wifi_off"
                                name: qsTr("Wi-Fi")
                                status: utilities.wifiStatus
                                on: wifi.enabled
                                onClicked: wifi.setEnabled(!wifi.enabled)
                            }
                            Tile {
                                glyph: bluetooth.radioOn ? "bluetooth" : "bluetooth_disabled"
                                name: qsTr("Bluetooth")
                                status: !bluetooth.radioOn ? qsTr("Off")
                                    : (bluetooth.connected[0] ?? qsTr("On"))
                                on: bluetooth.radioOn
                                onClicked: bluetooth.setRadio(!bluetooth.radioOn)
                            }
                            Tile {
                                visible: dnd.available
                                glyph: "do_not_disturb_on"
                                name: qsTr("Do not disturb")
                                // FrameToasts keeps Windows on "priority" to hide its banners; "alarms only" silences
                                // the toasts too
                                on: dnd.status === "alarms"
                                status: on ? qsTr("On") : qsTr("Off")
                                onClicked: dnd.setStatus(on ? "priority" : "alarms")
                            }
                            Tile {
                                visible: microphone.available
                                glyph: microphone.muted ? "mic_off" : "mic"
                                name: qsTr("Microphone")
                                status: microphone.muted ? qsTr("Muted") : qsTr("On")
                                on: !microphone.muted
                                onClicked: microphone.toggleMute()
                            }
                            Tile {
                                glyph: windowsTheme.dark ? "dark_mode" : "light_mode"
                                name: qsTr("Dark mode")
                                status: windowsTheme.dark ? qsTr("On") : qsTr("Off")
                                on: windowsTheme.dark
                                onClicked: windowsTheme.toggle()
                            }
                            Tile {
                                glyph: "energy_savings_leaf"
                                name: qsTr("Energy saver")
                                status: EnergySaver.active ? qsTr("On") : qsTr("Off")
                                on: EnergySaver.active
                                onClicked: EnergySaver.setActive(!EnergySaver.active)
                            }
                            Tile {
                                glyph: "coffee"
                                name: qsTr("Keep awake")
                                status: awake.running ? qsTr("On") : qsTr("Off")
                                on: awake.running
                                onClicked: awake.running ? awake.kill() : awake.run()
                            }
                            Tile {
                                glyph: "screenshot_region"
                                name: qsTr("Screenshot")
                                onClicked: {
                                    drawer.close()
                                    snip.start()
                                }
                            }
                            Tile {
                                glyph: "screen_record"
                                name: qsTr("Record")
                                on: utilities.recorder === "obs" ? obs.item?.recording?.active ?? false : utilities.recording
                                status: on ? qsTr("Recording") : utilities.recorder === "obs" ? "OBS" : "NVIDIA"
                                onClicked: {
                                    if (utilities.recorder === "obs") {
                                        obs.item?.toggleRecord()
                                        return
                                    }
                                    utilities.recording = !utilities.recording
                                    recordKeys.run()
                                }
                            }
                            // Windows asks before it empties the bin
                            Tile {
                                readonly property int count: bin.item?.itemCount ?? 0
                                readonly property real bytes: bin.item?.sizeBytes ?? 0

                                glyph: "delete"
                                name: qsTr("Recycle Bin")
                                status: count === 0 ? qsTr("Empty") : qsTr("%1 · %2").arg(count)
                                    .arg(bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : Math.ceil(bytes / 1e6) + " MB")
                                onClicked: if (count > 0) bin.item.empty()
                            }
                            Tile {
                                glyph: "settings"
                                name: qsTr("Settings")
                                onClicked: {
                                    drawer.close()
                                    settings.start()
                                }
                            }
                        }

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                const delta = Math.abs(event.angleDelta.y) >= Math.abs(event.angleDelta.x)
                                    ? event.angleDelta.y : event.angleDelta.x
                                // A reversed scroll starts over, so it never turns the page back first
                                tilePages.wheel = Math.sign(delta) === Math.sign(tilePages.wheel) ? tilePages.wheel + delta : delta
                                if (Math.abs(tilePages.wheel) >= 120) {
                                    tilePages.turn(tilePages.wheel < 0 ? 1 : -1)
                                    tilePages.wheel = 0
                                }
                            }
                        }
                        DragHandler {
                            id: pageDrag

                            target: null
                            xAxis.enabled: true
                            yAxis.enabled: false
                            enabled: tilePages.pages > 1
                            onActiveChanged: if (!active && Math.abs(translation.x) > 40)
                                tilePages.turn(translation.x < 0 ? 1 : -1)
                        }
                    }

                    // The page dots
                    Row {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.topMargin: -6
                        visible: tilePages.pages > 1
                        spacing: 6

                        Repeater {
                            model: tilePages.pages

                            delegate: Rectangle {
                                required property int index

                                width: index === tilePages.current ? 16 : 6
                                height: 6
                                radius: 3
                                color: index === tilePages.current ? utilities.textColor
                                    : dotHover.hovered ? utilities.secondaryColor : utilities.theme.colors.controlHover

                                Behavior on width {
                                    NumberAnimation { duration: 200 }
                                }
                                HoverHandler {
                                    id: dotHover
                                    cursorShape: Qt.PointingHandCursor
                                }
                                TapHandler {
                                    onTapped: tilePages.page = index
                                }
                            }
                        }
                    }

                    // The battery
                    RowLayout {
                        Layout.fillWidth: true
                        visible: battery.available
                        spacing: 6

                        Text {
                            visible: battery.available
                            text: battery.data.charging ? "battery_charging_full" : "battery_full"
                            color: utilities.secondaryColor
                            font.family: utilities.iconFont.family
                            font.pixelSize: 16
                        }
                        Label {
                            visible: battery.available
                            text: battery.data.percent + "%" + (battery.data.timeNatural ? " · " + battery.data.timeNatural : "")
                            color: utilities.secondaryColor
                            font.pixelSize: 11
                        }
                    }

                    // The last day's charge, and the apps that used the most of it
                    // shortcut: the levels are drawn evenly spaced though Windows records them at uneven times; space
                    // them by their stamps if the gaps look misleading
                    Dashboard.HistoryGraph {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        visible: battery.available && (batteryHistory.item?.levels.length ?? 0) > 1
                        values: batteryHistory.item?.levels.map(level => level.percent) ?? []
                        maximum: 100
                        lineColor: utilities.onColor
                        gridColor: utilities.theme.colors.divider
                        grid: false
                    }

                    Repeater {
                        model: battery.available ? (batteryHistory.item?.apps ?? []).slice(0, 3) : []

                        delegate: RowLayout {
                            id: drain

                            required property var modelData

                            Layout.fillWidth: true
                            spacing: 8

                            Image {
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                source: drain.modelData.icon
                                    ? drain.modelData.icon.replace(/\/\d+$/, "/" + batteryHistory.item.iconRevision) : ""
                                sourceSize: Qt.size(32, 32)
                                asynchronous: true
                            }
                            Label {
                                Layout.fillWidth: true
                                text: drain.modelData.name
                                elide: Text.ElideRight
                                font.pixelSize: 11
                            }
                            Label {
                                text: drain.modelData.percent + "%"
                                color: utilities.secondaryColor
                                font.pixelSize: 11
                            }
                        }
                    }
                }
            }

            // Updates: the fork's, and confirmed WinGet and Scoop packages, each to update or skip
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: updatesColumn.implicitHeight + 28
                radius: 18
                color: utilities.cardColor

                ColumnLayout {
                    id: updatesColumn

                    readonly property int listMaxHeight: 180
                    readonly property bool busy: updates.checking || inventoryCheck.running || themeCheck.running || packageInstaller.running
                    // Everything waiting, including the fork's theme update
                    readonly property int waiting: utilities.packageUpdates.length + (utilities.themeUpdate ? 1 : 0)
                    // Closed by default: the header's count, and its arrow opens the list
                    property bool open: false
                    readonly property bool listed: open && waiting > 0
                    onListedChanged: {
                        if (!listed && updateList)
                            updateList.contentY = 0
                    }

                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            text: qsTr("Updates")
                            font.pixelSize: 13
                            font.weight: 600
                        }
                        Label {
                            Layout.fillWidth: true
                            text: updatesColumn.busy ? qsTr("Checking…")
                                : updatesColumn.waiting > 0 ? (utilities.inventory?.scoopErrors?.length > 0
                                    ? qsTr("%1 waiting · partial").arg(updatesColumn.waiting) : qsTr("%1 waiting").arg(updatesColumn.waiting))
                                : utilities.inventory?.scoopErrors?.length > 0 ? qsTr("Some Scoop metadata unavailable")
                                : inventoryCheck.error || inventoryCheck.exitCode !== 0 || utilities.inventory?.trackingError ? qsTr("Package ownership unavailable")
                                : themeCheck.error || themeCheck.exitCode !== 0 ? qsTr("Theme check failed")
                                : updates.checked.getTime() > 0
                                    ? qsTr("Up to date · %1").arg(Qt.formatTime(updates.checked, Locale.ShortFormat))
                                    : qsTr("Not checked yet")
                            color: updatesColumn.waiting > 0 ? utilities.onColor : utilities.secondaryColor
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: updatesColumn.waiting > 0
                            text: updatesColumn.open ? "expand_less" : "expand_more"
                            color: openHover.hovered ? utilities.textColor : utilities.secondaryColor
                            font.family: utilities.iconFont.family
                            font.pixelSize: 18
                            Accessible.role: Accessible.Button
                            Accessible.name: updatesColumn.open ? qsTr("Hide updates") : qsTr("Show updates")

                            HoverHandler {
                                id: openHover

                                cursorShape: Qt.PointingHandCursor
                            }
                            TapHandler {
                                onTapped: updatesColumn.open = !updatesColumn.open
                            }
                        }
                        Text {
                            text: "refresh"
                            color: refreshHover.hovered ? utilities.textColor : utilities.secondaryColor
                            opacity: updatesColumn.busy ? 0.4 : 1
                            font.family: utilities.iconFont.family
                            font.pixelSize: 18
                            Accessible.role: Accessible.Button
                            Accessible.name: qsTr("Check for updates")

                            HoverHandler {
                                id: refreshHover

                                cursorShape: Qt.PointingHandCursor
                            }
                            TapHandler {
                                enabled: !updatesColumn.busy
                                onTapped: {
                                    updates.check("")
                                    inventoryCheck.run()
                                    themeCheck.run()
                                }
                            }
                        }
                    }

                    // Keep the header and bulk action fixed; all waiting updates can be reached by scrolling.
                    Flickable {
                        id: updateList
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(contentHeight, updatesColumn.listMaxHeight)
                        visible: updatesColumn.listed
                        contentWidth: width
                        contentHeight: updateRows.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        flickableDirection: Flickable.VerticalFlick
                        QQC.ScrollBar.vertical: QQC.ScrollBar {
                            id: updateScrollbar
                            policy: QQC.ScrollBar.AsNeeded
                            width: 8
                        }

                        ColumnLayout {
                            id: updateRows
                            // Keep room for the scrollbar even when the content fits, avoiding width changes.
                            width: Math.max(0, updateList.width - 10)
                            spacing: 10

                            UpdateRow {
                                visible: utilities.themeUpdate
                                glyph: "palette"
                                name: "Glazelia"
                                detail: `v${themeCheck.data?.localVersion ?? ""} r${themeCheck.data?.localRevision ?? 0} → v${themeCheck.data?.version ?? ""} r${themeCheck.data?.revision ?? 0} · ` + qsTr("Backs up config and restarts YASB")
                                action: qsTr("Update")
                                onInstall: themeUpdater.start()
                            }

                            Repeater {
                                id: packageRepeater
                                model: updatesColumn.listed ? utilities.packageUpdates : []

                                delegate: UpdateRow {
                                    required property var modelData

                                    glyph: modelData.source === "scoop" ? "inventory_2" : "deployed_code"
                                    name: modelData.name
                                    detail: `${modelData.installedVersion} → ${modelData.availableVersion}`
                                        + (modelData.source === "scoop" && utilities.inventory?.scoop.some(app =>
                                            app.id.toLowerCase() === modelData.id.toLowerCase() && app.admin) ? qsTr(" · sudo") : "")
                                    skippable: true
                                    onInstall: utilities.installPackages([modelData])
                                    onSkip: updates.skip(modelData.source, modelData.id)
                                }
                            }
                        }
                    }

                    // Update the managed packages in a single terminal; always visible below the list.
                    RowLayout {
                        Layout.fillWidth: true
                        visible: updatesColumn.listed && utilities.packageUpdates.length > 1
                        spacing: 8

                        Item { Layout.fillWidth: true }
                        Rectangle {
                            id: updateAllButton
                            implicitWidth: allLabel.implicitWidth + 20
                            implicitHeight: 26
                            radius: 13
                            color: allHover.hovered ? utilities.theme.colors.controlHover : utilities.offColor
                            Accessible.role: Accessible.Button
                            Accessible.name: allLabel.text

                            Label {
                                id: allLabel

                                anchors.centerIn: parent
                                text: qsTr("Update all (%1)").arg(utilities.packageUpdates.length)
                                font.pixelSize: 11
                                font.weight: 600
                            }
                            HoverHandler {
                                id: allHover

                                cursorShape: Qt.PointingHandCursor
                            }
                            TapHandler {
                                enabled: !updatesColumn.busy
                                onTapped: utilities.installPackages(utilities.packageUpdates)
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                visible: PowerModes.supported
                implicitHeight: modeColumn.implicitHeight + 28
                radius: 18
                color: utilities.cardColor

                ColumnLayout {
                    id: modeColumn

                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    Label {
                        text: qsTr("Power mode")
                        font.pixelSize: 13
                        font.weight: 600
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: PowerModes.modes

                            delegate: Rectangle {
                                id: mode

                                required property var modelData
                                readonly property bool current: modelData.id === PowerModes.acModeId

                                Layout.fillWidth: true
                                implicitHeight: 32
                                radius: 16
                                color: current ? utilities.onColor : modeHover.hovered
                                    ? utilities.theme.colors.controlHover : utilities.offColor

                                Label {
                                    anchors.centerIn: parent
                                    text: mode.modelData.id === "efficiency" ? qsTr("Efficiency")
                                        : mode.modelData.id === "performance" ? qsTr("Performance") : qsTr("Balanced")
                                    color: mode.current ? utilities.textOnAccentColor : utilities.textColor
                                    font.weight: mode.current ? 600 : 400
                                }

                                HoverHandler {
                                    id: modeHover

                                    cursorShape: Qt.PointingHandCursor
                                }

                                TapHandler {
                                    onTapped: PowerModes.setMode(mode.modelData.id, "ac")
                                }
                            }
                        }
                    }
                }
            }

            // Pomodoro: the part's time left in a ring, its controls and today's focus
            Rectangle {
                Layout.fillWidth: true
                // Its row's width counts in the panel's, so the controls stay inside with wider fonts or texts
                implicitWidth: pomodoroRow.implicitWidth + 28
                implicitHeight: pomodoroRow.implicitHeight + 28
                radius: 18
                color: utilities.cardColor

                RowLayout {
                    id: pomodoroRow

                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 14

                    Item {
                        implicitWidth: 64
                        implicitHeight: 64

                        Shape {
                            anchors.fill: parent
                            preferredRendererType: Shape.CurveRenderer

                            ShapePath {
                                fillColor: "transparent"
                                strokeColor: utilities.offColor
                                strokeWidth: 5
                                capStyle: ShapePath.RoundCap

                                PathAngleArc {
                                    centerX: 32
                                    centerY: 32
                                    radiusX: 28
                                    radiusY: 28
                                    startAngle: -90
                                    sweepAngle: 360
                                }
                            }

                            ShapePath {
                                fillColor: "transparent"
                                strokeColor: PomodoroTimer.phase === "focus" ? utilities.onColor
                                    : utilities.theme.colors.success
                                strokeWidth: 5
                                capStyle: ShapePath.RoundCap

                                PathAngleArc {
                                    centerX: 32
                                    centerY: 32
                                    radiusX: 28
                                    radiusY: 28
                                    startAngle: -90
                                    sweepAngle: 360 * Math.max(0.001, PomodoroTimer.progress)
                                }
                            }
                        }

                        Label {
                            anchors.centerIn: parent
                            text: utilities.clock(PomodoroTimer.secondsLeft)
                            font.pixelSize: 13
                            font.weight: 600
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Label {
                            text: PomodoroTimer.phase === "focus" ? qsTr("Focus")
                                : PomodoroTimer.phase === "short" ? qsTr("Short break") : qsTr("Long break")
                            font.pixelSize: 13
                            font.weight: 600
                        }

                        Label {
                            text: PomodoroTimer.phase === "focus"
                                ? qsTr("Session %1 of %2").arg(Math.min(PomodoroTimer.cycle + 1, pomodoro.settings.sessionsBeforeLongBreak))
                                    .arg(pomodoro.settings.sessionsBeforeLongBreak)
                                : qsTr("%1 of %2 done").arg(Math.min(PomodoroTimer.cycle, pomodoro.settings.sessionsBeforeLongBreak))
                                    .arg(pomodoro.settings.sessionsBeforeLongBreak)
                            color: utilities.secondaryColor
                            font.pixelSize: 11
                        }

                        Label {
                            text: qsTr("Today: %1 · %2 min").arg(PomodoroTimer.sessionsToday)
                                .arg(Math.round(PomodoroTimer.focusSecondsToday / 60))
                            color: utilities.secondaryColor
                            font.pixelSize: 11
                        }
                    }

                    Toggle {
                        glyph: PomodoroTimer.running ? "pause" : "play_arrow"
                        name: PomodoroTimer.running ? qsTr("Pause") : qsTr("Start")
                        on: PomodoroTimer.running
                        onClicked: PomodoroTimer.toggle()
                    }

                    Toggle {
                        glyph: "skip_next"
                        name: qsTr("Skip")
                        onClicked: PomodoroTimer.skip()
                    }

                    Toggle {
                        glyph: "restart_alt"
                        name: qsTr("Reset")
                        // Dimmed, not hidden, so the panel keeps its width when a session starts
                        enabled: PomodoroTimer.started
                        opacity: enabled ? 1 : 0.4
                        onClicked: PomodoroTimer.reset()
                    }
                }
            }
        }
    }
}
