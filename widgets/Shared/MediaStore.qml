pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb

QtObject {
    id: store

    property var consumers: ({})
    readonly property bool desktopActive: Object.values(consumers).some(c => c.desktop && c.visible)
    readonly property bool timelineActive: Object.values(consumers).some(c => !c.desktop && c.visible)
    readonly property bool mediaActive: Object.values(consumers).some(c => !c.desktop && c.visible && c.lyrics)
    readonly property bool lyricsActive: mediaActive || Object.values(consumers).some(c => c.desktop && c.visible && c.lyrics)

    function demand(key: string, desktop: bool, visible: bool, lyrics: bool) {
        const next = Object.assign({}, consumers)
        next[key] = { desktop, visible, lyrics }
        consumers = next
    }
    function release(key: string) {
        const next = Object.assign({}, consumers)
        delete next[key]
        consumers = next
    }

    readonly property NowPlaying player: NowPlaying {
        positionInterval: store.lyricsActive ? 250 : store.timelineActive ? 1000 : 30000
    }
    readonly property string trackKey: player.available && player.title
        ? JSON.stringify([player.appId, player.title, player.artist, player.albumTitle]) : ""
    property real playhead: 0
    property real anchorPosition: 0
    property real anchorTime: 0
    property real pendingOffset: 0

    function estimate(): real {
        const value = player.playing ? anchorPosition + (Date.now() - anchorTime) / 1000 : anchorPosition
        return Math.max(0, player.duration > 0 ? Math.min(player.duration, value) : value)
    }
    function anchor(position: real) {
        pendingOffset = 0
        anchorPosition = Math.max(0, position)
        anchorTime = Date.now()
        playhead = estimate()
    }
    function syncPosition() {
        const offset = player.position - estimate()
        // One late position update is common. Two similar offsets confirm
        // a small backward seek without resetting the clock on every tick.
        const backward = offset <= -0.5
        if (!player.playing || offset > 0.02 || offset < -1.5
                || (backward && Math.abs(offset - pendingOffset) <= 0.25))
            anchor(player.position)
        else
            pendingOffset = backward ? offset : 0
    }

    onTrackKeyChanged: anchor(player.position)
    onLyricsActiveChanged: if (lyricsActive) anchor(player.position)
    onTimelineActiveChanged: if (timelineActive) anchor(player.position)
    Component.onCompleted: anchor(player.position)

    readonly property Connections playerConnections: Connections {
        target: store.player
        function onPlayingChanged() { store.anchor(store.player.position) }
        function onPositionChanged() { store.syncPosition() }
    }
    readonly property Timer clock: Timer {
        interval: store.mediaActive ? 33 : store.lyricsActive ? 50 : 1000
        repeat: true
        running: (store.lyricsActive || store.timelineActive) && store.player.playing
        triggeredOnStart: true
        onTriggered: store.playhead = store.estimate()
    }
}
