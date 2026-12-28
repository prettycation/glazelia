pragma Singleton
import QtQuick
import Yasb
import "State.js" as State
import "../../FrameWelcome"

QtObject {
    id: root

    property var state: State.initial()
    readonly property bool enabled: !!ThemeSettings.check.data?.wiri
    readonly property bool connected: enabled && stream.running && state.gotWorkspaces && state.gotWindows
    readonly property string lastError: actionError || streamError
    property string streamError: ""
    property string actionError: ""
    property var pendingId: null
    property var pendingHwnd: null
    property bool overviewOpen: false
    property string configPath: ""
    property string configError: ""
    property int configRevision: 0

    function focus(hwnd: var): void {
        if (!connected || !state.windows.some(w => w.id === hwnd))
            return
        if (action.running) {
            pendingHwnd = hwnd
            pendingId = null
            return
        }
        actionError = ""
        action.command = ["wiri-ctl.exe", "raw-request", JSON.stringify({
            type: "focus_window", data: {window_hwnd: hwnd}
        })]
        action.run()
    }

    function reset(): void {
        state = State.initial()
        overviewOpen = false
        configPath = ""
        configError = ""
        pendingId = null
        pendingHwnd = null
    }

    function activate(id: var): void {
        if (!connected || !Number.isSafeInteger(id) || !state.workspaces.some(w => w.id === id))
            return
        if (action.running) {
            pendingId = id
            pendingHwnd = null
            return
        }
        actionError = ""
        // Unlike the index-based CLI, this typed request targets the exact output.
        action.command = ["wiri-ctl.exe", "raw-request", JSON.stringify({
            Action: {FocusWorkspace: {reference: {Id: id}}}
        })]
        action.run()
    }

    function drain(): void {
        const id = pendingId
        const hwnd = pendingHwnd
        pendingId = null
        pendingHwnd = null
        if (id !== null) activate(id)
        else if (hwnd !== null) focus(hwnd)
    }

    readonly property Process stream: Process {
        command: ["wiri-ctl.exe", "events", "--stream", "--filter",
                  "workspaces_changed,windows_changed,workspace_activated,workspace_active_window_changed,workspace_urgency_changed,window_opened_or_changed,window_closed,window_focus_changed,window_urgency_changed,overview_opened_or_closed,config_loaded"]
        format: "jsonLines"
        encoding: "utf-8"
        // Persistent subscription: YASB schedules another run after exit.
        interval: 2000
        active: root.enabled
        onReceived: value => {
            root.streamError = ""
            root.state = State.reduce(root.state, value)
            if (value.type === "overview_opened_or_closed")
                root.overviewOpen = !!value.data?.is_open
            if (value.type === "config_loaded") {
                root.configPath = value.data?.config_path || ""
                root.configError = value.data?.error || ""
                root.configRevision++
            }
        }
        onFinished: root.reset()
        onFailed: error => {
            root.streamError = String(error || stream.errorOutput || "")
            root.reset()
        }
    }

    readonly property Process action: Process {
        format: "json"
        encoding: "utf-8"
        timeout: 7000
        onFinished: {
            root.actionError = data?.Err || (data?.success === false ? data.error : "")
            root.drain()
        }
        onFailed: error => {
            root.actionError = error
            root.drain()
        }
    }
}

