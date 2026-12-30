import QtQuick
import Yasb
import "../Wiri/State.js" as Pills

QtObject {
    id: root

    property string screenName: ""
    property string outputName: ""
    property var appIcons: ({})
    readonly property bool connected: LeopardStore.connected
    readonly property string error: LeopardStore.lastError
    readonly property string resolvedOutput: Pills.resolveOutput(LeopardStore.state.workspaces, screenName, outputName)
    readonly property WindowList tracker: WindowList {}
    // The two managers expose the same pill model. Never guess a monitor
    // when more than one device exists and the screen name is ambiguous.
    readonly property var workspaces: connected
        ? Pills.project(LeopardStore.state, resolvedOutput, true, false, appIcons, tracker.windows)
        : []

    function activateWorkspace(id: var): void {
        LeopardStore.activate(id)
    }
}
