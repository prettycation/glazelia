import QtQuick
import Yasb
import "../../Shared"
import "FifthsState.js" as State
import "FifthsArt.js" as Art

Item {
    id: scene

    required property var colors
    property var animation: State.create()
    property real pendingTime: 0
    property real frameBudget: 0
    property bool dirty: true

    onColorsChanged: surface.requestPaint()
    readonly property bool capturing: visible && RuntimeStore.pythonAvailable
    onCapturingChanged: {
        if (capturing) {
            startup.restart()
        } else {
            startup.stop()
            if (capture.running)
                capture.kill()
            animation = State.create()
            pendingTime = 0
            frameBudget = 0
            dirty = true
        }
    }

    function stopped() {
        State.receive(animation, null)
        if (capturing) {
            startup.interval = 2000
            startup.restart()
        }
    }

    Component.onCompleted: if (capturing) startup.restart()

    Timer {
        id: startup
        interval: 500
        onTriggered: if (scene.capturing && !capture.running) capture.run()
    }

    Process {
        id: capture
        readonly property string script: decodeURIComponent(Qt.resolvedUrl("../scripts/audio_features.py")
            .toString().replace(/^file:\/\/\//, ""))
        command: ["python.exe", "-I", script]
        format: "jsonLines"
        onReceived: value => {
            if (value && value.chroma && value.chroma.length === 12) {
                State.receive(scene.animation, value)
                if (value.playing)
                    scene.dirty = true
            } else {
                State.receive(scene.animation, null)
            }
        }
        onFinished: scene.stopped()
        onFailed: scene.stopped()
    }

    FrameAnimation {
        running: scene.visible && scene.dirty
        onTriggered: {
            const dt = Math.min(frameTime, 0.12)
            scene.pendingTime += dt
            scene.frameBudget += dt
            const interval = scene.animation.playing ? 1 / 60 : 1 / 30
            if (scene.frameBudget + 0.001 < interval)
                return
            scene.frameBudget = Math.max(0, scene.frameBudget - interval) % interval
            State.advance(scene.animation, scene.pendingTime)
            scene.pendingTime = 0
            const moving = scene.animation.playing || scene.animation.bass > 0.002
                || scene.animation.nodes.some(node => node.energy > 0.002 || node.ring > 0.002)
            surface.requestPaint()
            scene.dirty = moving
            if (!moving)
                scene.frameBudget = 0
        }
    }

    Canvas {
        id: surface
        anchors.fill: parent
        onAvailableChanged: if (available) requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: Art.draw(getContext("2d"), width, height, scene.animation, scene.colors,
                          State.beatPhase(scene.animation))
    }
}
