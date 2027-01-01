pragma Singleton
import QtQuick

QtObject {
    property bool lyricsActive: false
    property real playhead: 0
    property string trackKey: ""
    property var player: ({
        available: false, title: "", artist: "", albumTitle: "", duration: 180, playing: false
    })
}
