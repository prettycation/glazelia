pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Yasb
import Yasb.Bar
import Yasb.Themes
import "../FrameWelcome"
import "../Shared"
import "../Shared/Wiri" as Wiri
import "../Shared/LeopardWM" as Leopard

// GlazeWM reports the focused container's split. Wiri and LeopardWM scroll horizontally.
Item {
    id: control

    required property BarBase bar
    readonly property Theme theme: bar.theme
    property int iconSize: 18
    property string glazeConfigPath: FileStore.resolve(Environment.value("GLAZEWM_CONFIG_PATH") || "~/.glzr/glazewm/config.yaml")
    property string configPath: isWiri ? WindowManagerStore.wiriConfigPath
        : isLeopard ? FileStore.resolve("%APPDATA%/leopardwm/config/config.toml") : glazeConfigPath
    readonly property bool isGlaze: WindowManagerStore.selected === "glazewm"
    readonly property bool isWiri: WindowManagerStore.selected === "wiri"
    readonly property bool isLeopard: WindowManagerStore.selected === "leopardwm"
    readonly property string managerName: isWiri ? "Wiri" : isLeopard ? "LeopardWM" : "GlazeWM"
    readonly property var focusedHwnd: Wiri.WiriStore.state.windows.find(w => w.is_focused)?.id ?? null
    readonly property bool focusedWindow: focusedHwnd !== null
    readonly property bool busy: command.running || switcher.running
    readonly property bool canStart: installed && !running && !WindowManagerStore.otherRunning
    readonly property string switchScript: FileStore.resolve("%USERPROFILE%/Documents/Scripts/Switch-WindowManager.ps1")
    property bool hasSwitcher: FileStore.exists(switchScript)
    readonly property var switchTargets: !hasSwitcher ? [] : [
        { name: "GlazeWM", installed: WindowManagerStore.glazeInstalled },
        { name: "Wiri", installed: WindowManagerStore.wiriInstalled },
        { name: "LeopardWM", installed: WindowManagerStore.leopardInstalled }
    ].filter(m => m.installed && (m.name !== managerName || WindowManagerStore.otherRunning))
    readonly property string installedCli: Environment.value("ProgramFiles") + "/glzr.io/GlazeWM/cli/glazewm.exe"
    property string cli: FileStore.exists(installedCli) ? installedCli : "glazewm"
    readonly property bool running: isWiri ? Wiri.WiriStore.connected
        : isLeopard ? WindowManagerStore.leopardConnected : tiling.connected
    property string glazeVersion: ""
    property string wiriVersion: ""
    property string leopardVersion: ""
    readonly property string version: isWiri ? wiriVersion : isLeopard ? leopardVersion : glazeVersion
    // Null means no valid pause-state response (e.g. an older GlazeWM version).
    property var paused: null
    property string problem: ""
    readonly property color stateColor: !running ? theme.colors.critical : paused === true ? theme.colors.warning : theme.colors.accent
    readonly property bool installed: running || (isWiri ? WindowManagerStore.wiriInstalled
        : isLeopard ? WindowManagerStore.leopardInstalled : version !== "" || WindowManagerStore.glazeInstalled)
    readonly property string direction: isGlaze ? tiling.direction : "horizontal"
    property font popupFont
    popupFont.family: theme.popup.font.family
    popupFont.pixelSize: 12

    readonly property bool available: installed || switchTargets.length > 0
    implicitWidth: available ? iconSize : 0
    implicitHeight: available ? iconSize + 8 : 0
    visible: available

    function invoke(args: var) {
        if (busy)
            return
        problem = ""
        command.command = [isWiri ? "wiri-ctl.exe" : isLeopard ? "lwm.exe" : cli, ...args]
        command.run()
    }

    function switchManager(name: string) {
        if (busy)
            return
        if (!FileStore.exists(switchScript)) {
            hasSwitcher = false
            problem = qsTr("Window manager switch script not found")
            return
        }
        problem = ""
        switcher.initialSelection = ThemeSettings.windowManager
        switcher.targetName = name
        switcher.run()
    }

    function startManager() {
        if (!canStart || busy)
            return
        problem = ""
        // The switcher also starts the AutoHotkey bindings for LeopardWM.
        if (isLeopard || FileStore.exists(switchScript)) {
            switchManager(managerName)
        } else if (isWiri) {
            launcher.command = FileStore.exists(configPath) ? ["wiri.exe", "--config", configPath] : ["wiri.exe"]
            launcher.start()
        } else
            invoke(FileStore.exists(configPath) ? ["start", "--config", configPath] : ["start"])
    }

    function refreshPause() {
        if (isGlaze && running && !pauseQuery.running)
            pauseQuery.run()
    }

    onRunningChanged: {
        if (running)
            refreshPause()
        else
            paused = null
    }

    GlazewmTiling {
        id: tiling
    }

    GlazewmBindingModes {
        id: bindingModes
    }

    Process {
        id: versionCheck
        command: [control.cli, "--version"]
        onFinished: code => {
            if (code === 0)
                control.glazeVersion = output.trim()
        }
    }

    Process {
        id: launcher
    }
    Process {
        id: switcher
        property string targetName: ""
        property string initialSelection: ""
        command: ["pwsh.exe", "-NoProfile", "-NonInteractive", "-File", control.switchScript, "-Manager", targetName]
        onFinished: code => {
            if (WindowManagerStore.discovery.active)
                WindowManagerStore.discovery.run()
            if (code !== 0) {
                control.problem = errorOutput.trim() || qsTr("Window manager command failed")
                return
            }
            // A selection edited in Settings while the switch runs takes precedence.
            if (initialSelection !== "auto" && ThemeSettings.windowManager === initialSelection
                    && initialSelection !== targetName.toLowerCase())
                ThemeSettings.set("windowManager", targetName.toLowerCase())
        }
        onFailed: error => control.problem = errorOutput.trim() || error
    }
    Process {
        id: wiriVersionCheck
        command: ["wiri-ctl.exe", "--version"]
        onFinished: code => { if (code === 0) control.wiriVersion = output.trim() }
    }
    Process {
        id: leopardVersionCheck
        command: ["lwm.exe", "--version"]
        onFinished: control.leopardVersion = output.trim()
    }
    Connections {
        target: WindowManagerStore
        function onSelectedChanged() {
            control.paused = null
            control.problem = ""
            control.refreshPause()
        }
        function onWiriInstalledChanged() {
            if (WindowManagerStore.wiriInstalled) wiriVersionCheck.run()
        }
        function onGlazeInstalledChanged() {
            if (WindowManagerStore.glazeInstalled) versionCheck.run()
        }
        function onLeopardInstalledChanged() {
            if (WindowManagerStore.leopardInstalled) leopardVersionCheck.run()
        }
    }

    Process {
        id: pauseQuery
        command: [control.cli, "query", "paused"]
        onFinished: code => {
            if (!control.running || !control.isGlaze)
                return
            try {
                const response = JSON.parse(output)
                control.paused = code === 0 && response.success && typeof response.data === "boolean" ? response.data : null
            } catch (e) {
                control.paused = null
            }
        }
        onFailed: control.paused = null
    }

    Process {
        id: command
        onFinished: code => {
            if (code !== 0)
                control.problem = qsTr("Window manager command failed")
            else if (output.trim() !== "") {
                try {
                    const response = JSON.parse(output)
                    if (response.Err)
                        control.problem = String(response.Err)
                    else if (response.success === false)
                        control.problem = response.error || qsTr("Window manager command failed")
                } catch (e) {
                    // The start command does not return an IPC response.
                }
            }
            control.refreshPause()
        }
        onFailed: error => control.problem = error
    }

    Process {
        id: editor
        command: ["notepad.exe", control.configPath]
    }

    Component.onCompleted: {
        if (WindowManagerStore.glazeInstalled || tiling.connected) versionCheck.run()
        if (WindowManagerStore.wiriInstalled) wiriVersionCheck.run()
        if (WindowManagerStore.leopardInstalled || WindowManagerStore.leopardConnected) leopardVersionCheck.run()
    }

    Timer {
        interval: 4000
        repeat: true
        running: control.running && control.isGlaze
        onTriggered: control.refreshPause()
    }

    component SplitIcon: Item {
        id: split
        property int size: control.iconSize
        property string direction: control.direction
        property color tint: control.stateColor
        implicitWidth: size
        implicitHeight: size

        Rectangle {
            anchors.fill: parent
            radius: 3
            color: Qt.alpha(split.tint, 0.16)
            border.color: split.tint
            border.width: 1.5
        }
        Rectangle {
            anchors.centerIn: parent
            width: split.direction === "horizontal" ? 2 : split.width - 4
            height: split.direction === "horizontal" ? split.height - 4 : 2
            color: split.tint
            radius: 1
            visible: split.direction === "horizontal" || split.direction === "vertical"
        }
    }

    SplitIcon {
        anchors.centerIn: parent
    }

    component PanelButton: Rectangle {
        id: button
        required property string label
        signal tapped()
        Layout.fillWidth: true
        implicitWidth: caption.implicitWidth + 12
        implicitHeight: 30
        radius: 8
        color: !enabled ? "transparent" : tap.pressed ? control.theme.colors.controlPressed
            : hover.hovered ? control.theme.colors.controlHover : control.theme.colors.control
        border.width: 1
        border.color: control.theme.colors.controlBorder
        opacity: enabled ? 1 : 0.45
        Text {
            id: caption
            anchors.centerIn: parent
            text: button.label
            color: control.theme.colors.text
            font: control.popupFont
        }
        HoverHandler {
            id: hover
            enabled: button.enabled
            cursorShape: Qt.PointingHandCursor
        }
        TapHandler {
            id: tap
            enabled: button.enabled
            onTapped: button.tapped()
        }
    }

    property Component popout: Component {
        ColumnLayout {
            spacing: 8
            Component.onCompleted: control.hasSwitcher = FileStore.exists(control.switchScript)

            RowLayout {
                spacing: 10
                SplitIcon { size: 28 }
                ColumnLayout {
                    spacing: 0
                    Text {
                        text: control.managerName
                        color: control.theme.colors.text
                        font.family: control.popupFont.family
                        font.pixelSize: 15
                        font.weight: 600
                    }
                    Text {
                        text: control.version || qsTr("Version unknown")
                        color: control.theme.colors.textSecondary
                        font: control.popupFont
                    }
                }
            }
            Text {
                text: switcher.running ? qsTr("Switching to %1…").arg(switcher.targetName)
                    : !control.installed ? qsTr("Not installed")
                    : !control.running ? qsTr("Stopped")
                    : control.paused === true ? qsTr("Paused")
                    : control.paused === null ? qsTr("Connected")
                    : qsTr("Running")
                color: control.stateColor
                font: control.popupFont
            }
            Text {
                visible: control.isGlaze && control.running && bindingModes.active
                text: qsTr("Binding mode: %1").arg(bindingModes.displayName)
                color: control.theme.colors.textSecondary
                font: control.popupFont
            }
            Text {
                visible: control.switchTargets.length > 0
                text: qsTr("Switch to")
                color: control.theme.colors.textSecondary
                font: control.popupFont
            }
            RowLayout {
                visible: control.switchTargets.length > 0
                spacing: 6
                Repeater {
                    model: control.switchTargets
                    delegate: PanelButton {
                        required property var modelData
                        enabled: !control.busy
                        label: modelData.name
                        onTapped: control.switchManager(modelData.name)
                    }
                }
            }
            GridLayout {
                columns: 2
                columnSpacing: 6
                rowSpacing: 6

                Repeater {
                    model: control.isLeopard ? [
                        { label: qsTr("Start"), enabled: control.canStart, args: [] },
                        { label: qsTr("Exit"), enabled: control.running, args: ["stop"] },
                        { label: qsTr("Reload config"), enabled: control.running, args: ["reload"] },
                        { label: qsTr("Toggle pause"), enabled: control.running, args: ["toggle-pause"] },
                        { label: qsTr("Overview"), enabled: control.running, args: ["toggle-overview"] },
                        { label: qsTr("Floating"), enabled: control.running, args: ["toggle-floating"] },
                        { label: qsTr("Fullscreen"), enabled: control.running, args: ["toggle-fullscreen"] },
                        { label: qsTr("Preset width"), enabled: control.running, args: ["cycle-width"] },
                        { label: qsTr("Center column"), enabled: control.running, args: ["center-column"] },
                        { label: qsTr("Tab layout"), enabled: control.running, args: ["toggle-tabbed"] }
                    ] : control.isWiri ? [
                        { label: qsTr("Start"), enabled: control.canStart, args: [] },
                        { label: qsTr("Exit"), enabled: control.running, args: ["quit"] },
                        { label: qsTr("Reload config"), enabled: control.running, args: ["reload-config"] },
                        { label: qsTr("Overview"), enabled: control.running, args: ["action", "toggle-overview"] },
                        { label: qsTr("Floating"), enabled: control.running && control.focusedWindow, args: ["action", "toggle-window-floating", "--id", String(control.focusedHwnd)] },
                        { label: qsTr("Fullscreen"), enabled: control.running && control.focusedWindow, args: ["action", "fullscreen-window", "--id", String(control.focusedHwnd)] },
                        { label: qsTr("Preset width"), enabled: control.running && control.focusedWindow, args: ["action", "switch-preset-column-width"] },
                        { label: qsTr("Center column"), enabled: control.running && control.focusedWindow, args: ["action", "center-column"] },
                        { label: qsTr("Tab layout"), enabled: control.running && control.focusedWindow, args: ["action", "toggle-column-tabbed-display"] }
                    ] : [
                        { label: qsTr("Start"), enabled: control.canStart, args: [] },
                        { label: qsTr("Exit"), enabled: control.running && control.paused !== true, args: ["command", "wm-exit"] },
                        { label: qsTr("Reload config"), enabled: control.running && control.paused !== true, args: ["command", "wm-reload-config"] },
                        { label: control.paused === true ? qsTr("Resume") : control.paused === false ? qsTr("Pause") : qsTr("Toggle pause"),
                          enabled: control.running, args: ["command", "wm-toggle-pause"] },
                        { label: qsTr("Horizontal split"), enabled: control.running && control.direction !== "horizontal" && control.paused !== true,
                          args: ["command", "set-tiling-direction", "horizontal"] },
                        { label: qsTr("Vertical split"), enabled: control.running && control.direction !== "vertical" && control.paused !== true,
                          args: ["command", "set-tiling-direction", "vertical"] },
                        { label: qsTr("Toggle floating"), enabled: control.running && control.paused !== true, args: ["command", "toggle-floating"] },
                        { label: qsTr("Toggle fullscreen"), enabled: control.running && control.paused !== true, args: ["command", "toggle-fullscreen"] }
                    ]

                    delegate: PanelButton {
                        required property var modelData
                        enabled: modelData.enabled && !control.busy
                        implicitWidth: 110
                        label: modelData.label
                        onTapped: modelData.args.length ? control.invoke(modelData.args) : control.startManager()
                    }
                }
            }
            PanelButton {
                enabled: control.installed && !control.busy
                label: qsTr("Edit config and keybindings")
                onTapped: editor.start()
            }
            Text {
                Layout.fillWidth: true
                Layout.preferredWidth: 226
                visible: text !== ""
                textFormat: Text.PlainText
                text: control.problem || (WindowManagerStore.otherRunning ? qsTr("Another window manager is connected") : "")
                    || (control.isWiri ? Wiri.WiriStore.configError || Wiri.WiriStore.actionError : "")
                    || (control.isLeopard && !control.busy ? Leopard.LeopardStore.lastError : "")
                wrapMode: Text.Wrap
                color: control.theme.colors.critical
                font: control.popupFont
            }
        }
    }
}
