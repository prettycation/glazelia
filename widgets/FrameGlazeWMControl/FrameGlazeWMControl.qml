pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Yasb
import Yasb.Bar
import Yasb.Themes
import "../Shared"
import "../Shared/Wiri" as Wiri

// GlazeWM's native control panel. The indicator describes the focused container's split,
// not a simulated whole-workspace layout.
Item {
    id: control

    required property BarBase bar
    readonly property Theme theme: bar.theme
    property int iconSize: 18
    property string glazeConfigPath: FileStore.resolve(Environment.value("GLAZEWM_CONFIG_PATH") || "~/.glzr/glazewm/config.yaml")
    property string configPath: isWiri ? WindowManagerStore.wiriConfigPath : glazeConfigPath
    readonly property bool isWiri: WindowManagerStore.selected === "wiri"
    readonly property var focusedHwnd: Wiri.WiriStore.state.windows.find(w => w.is_focused)?.id ?? null
    readonly property bool focusedWindow: focusedHwnd !== null
    readonly property bool canStart: !running && !WindowManagerStore.otherRunning
    readonly property string installedCli: Environment.value("ProgramFiles") + "/glzr.io/GlazeWM/cli/glazewm.exe"
    property string cli: FileStore.exists(installedCli) ? installedCli : "glazewm"
    readonly property bool running: isWiri ? Wiri.WiriStore.connected : tiling.connected
    property string glazeVersion: ""
    property string wiriVersion: ""
    readonly property string version: isWiri ? wiriVersion : glazeVersion
    // Null means no valid pause-state response (e.g. an older GlazeWM version).
    property var paused: null
    property string problem: ""
    readonly property color stateColor: !running ? theme.colors.critical : paused === true ? theme.colors.warning : theme.colors.accent
    readonly property bool installed: running || (isWiri ? WindowManagerStore.wiriInstalled : version !== "" || WindowManagerStore.glazeInstalled)
    readonly property string direction: isWiri ? "horizontal" : tiling.direction
    property font popupFont
    popupFont.family: theme.popup.font.family
    popupFont.pixelSize: 12

    implicitWidth: installed ? iconSize : 0
    implicitHeight: installed ? iconSize + 8 : 0
    visible: installed

    function invoke(args: var) {
        if (command.running)
            return
        problem = ""
        command.command = [isWiri ? "wiri-ctl.exe" : cli, ...args]
        command.run()
    }

    function startManager() {
        if (!canStart)
            return
        if (isWiri) {
            launcher.command = FileStore.exists(configPath) ? ["wiri.exe", "--config", configPath] : ["wiri.exe"]
            launcher.start()
        } else
            invoke(FileStore.exists(configPath) ? ["start", "--config", configPath] : ["start"])
    }

    function refreshPause() {
        if (!isWiri && running && !pauseQuery.running)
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
        id: wiriVersionCheck
        command: ["wiri-ctl.exe", "--version"]
        onFinished: code => { if (code === 0) control.wiriVersion = output.trim() }
    }
    Connections {
        target: WindowManagerStore
        function onWiriInstalledChanged() {
            if (WindowManagerStore.wiriInstalled) wiriVersionCheck.run()
        }
        function onGlazeInstalledChanged() {
            if (WindowManagerStore.glazeInstalled) versionCheck.run()
        }
    }

    Process {
        id: pauseQuery
        command: [control.cli, "query", "paused"]
        onFinished: code => {
            if (!control.running || control.isWiri)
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
    }
    onIsWiriChanged: paused = null

    Timer {
        interval: 4000
        repeat: true
        running: control.running && !control.isWiri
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

    property Component popout: Component {
        ColumnLayout {
            spacing: 8

            RowLayout {
                spacing: 10
                SplitIcon { size: 28 }
                ColumnLayout {
                    spacing: 0
                    Text {
                        text: control.isWiri ? "Wiri" : "GlazeWM"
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
                text: !control.running ? qsTr("Stopped")
                    : control.paused === true ? qsTr("Paused")
                    : control.paused === null ? qsTr("Connected")
                    : qsTr("Running")
                color: control.stateColor
                font: control.popupFont
            }
            Text {
                visible: !control.isWiri && control.running && bindingModes.active
                text: qsTr("Binding mode: %1").arg(bindingModes.displayName)
                color: control.theme.colors.textSecondary
                font: control.popupFont
            }
            GridLayout {
                columns: 2
                columnSpacing: 6
                rowSpacing: 6

                Repeater {
                    model: control.isWiri ? [
                        { label: qsTr("Start"), enabled: control.canStart, args: [] },
                        { label: qsTr("Exit"), enabled: control.running, args: ["quit"] },
                        { label: qsTr("Reload config"), enabled: control.running, args: ["raw-request", JSON.stringify({type:"reload_config", data:{}})] },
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

                    delegate: Rectangle {
                        id: button
                        required property var modelData
                        readonly property bool usable: modelData.enabled && !command.running
                        Layout.fillWidth: true
                        implicitWidth: 110
                        implicitHeight: 30
                        radius: 8
                        color: !usable ? "transparent" : tap.pressed ? control.theme.colors.controlPressed
                            : hover.hovered ? control.theme.colors.controlHover : control.theme.colors.control
                        border.width: 1
                        border.color: control.theme.colors.controlBorder
                        opacity: usable ? 1 : 0.45
                        Text {
                            anchors.centerIn: parent
                            text: button.modelData.label
                            color: control.theme.colors.text
                            font: control.popupFont
                        }
                        HoverHandler {
                            id: hover
                            enabled: button.usable
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            id: tap
                            enabled: button.usable
                            onTapped: button.modelData.args.length ? control.invoke(button.modelData.args) : control.startManager()
                        }
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                color: editorHover.hovered ? control.theme.colors.controlHover : control.theme.colors.control
                Text {
                    anchors.centerIn: parent
                    text: qsTr("Edit config and keybindings")
                    color: control.theme.colors.text
                    font: control.popupFont
                }
                HoverHandler { id: editorHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: editor.start() }
            }
            Text {
                Layout.fillWidth: true
                visible: text !== ""
                text: control.problem || (control.isWiri ? Wiri.WiriStore.configError || Wiri.WiriStore.actionError : "") || (WindowManagerStore.otherRunning ? qsTr("Another window manager is connected") : "")
                wrapMode: Text.Wrap
                color: control.theme.colors.critical
                font: control.popupFont
            }
        }
    }
}
