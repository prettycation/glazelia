pragma Singleton
import QtQuick
import Yasb
import "../../FrameWelcome"
import "State.js" as State

QtObject {
    id: root

    readonly property bool enabled: !!ThemeSettings.check.data?.leopardwm
    readonly property string cli: ThemeSettings.check.data?.leopardCli || "lwm.exe"
    readonly property bool streaming: stream.running
    readonly property bool connected: enabled && streaming && state.revision >= 0
    readonly property string lastError: actionError || streamError
    property string streamError: ""
    property string actionError: ""
    property var state: State.empty()
    property var feed: null
    property var pendingId: null

    function reset(): void {
        deadline.stop()
        feed = null
        pendingId = null
        state = State.empty()
        actionError = ""
    }

    function disconnectStream(reason: string): void {
        streamError = reason
        reset()
        if (stream.running)
            stream.kill()
    }

    // Stop explicitly if the executable disappears during a subscription.
    onEnabledChanged: {
        if (!enabled && stream)
            disconnectStream("")
    }
    onStreamingChanged: {
        if (streaming) {
            streamError = ""
            feed = State.assembler()
            deadline.restart()
        }
    }

    readonly property Timer deadline: Timer {
        interval: 10000
        onTriggered: root.disconnectStream(qsTr("Workspace snapshot timed out"))
    }

    readonly property Process stream: Process {
        command: [root.cli, "subscribe", "--events", "workspace_state"]
        encoding: "utf-8"
        // Reject malformed frames immediately instead of skipping a bad chunk.
        format: "lines"
        // WindowManagerStore starts and reconnects this stream after discovery.
        onReceived: line => {
            if (!root.feed)
                return
            try {
                const frame = JSON.parse(line)
                const snapshot = root.feed(frame)
                if (frame.type === "workspace_snapshot_begin")
                    root.deadline.restart()
                if (snapshot) {
                    root.deadline.stop()
                    root.state = snapshot
                }
            } catch (error) {
                root.disconnectStream(String(error))
            }
        }
        onFinished: root.reset()
        onFailed: error => {
            if (root.enabled && !root.streamError)
                root.streamError = String(error || root.stream.errorOutput)
            root.reset()
        }
    }

    function activate(id: var): void {
        if (!connected)
            return
        const command = State.workspaceCommand(cli, state, id)
        if (!command)
            return
        if (action.running) {
            pendingId = id
            return
        }
        actionError = ""
        action.command = command
        action.run()
    }

    function drain(): void {
        const id = pendingId
        pendingId = null
        if (id !== null)
            activate(id)
    }

    readonly property Process action: Process {
        encoding: "utf-8"
        timeout: 7000
        onFinished: root.drain()
        onFailed: error => {
            root.actionError = String(error || root.action.errorOutput)
            root.drain()
        }
    }
}
