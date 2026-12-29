pragma ComponentBehavior: Bound

import QtQuick
import "../../Shared"

Item {
    id: view

    required property string title
    required property real duration
    required property real position
    required property string fontFamily
    required property color highlightColor
    clip: true

    CloudLyrics {
        anchors.fill: parent
        lines: LyricsStore.displayLines
        position: view.position
        duration: view.duration
        highlightColor: view.highlightColor
        fontFamily: view.fontFamily
    }

    // Three descending guide marks echo the lyric layout at rest.
    Item {
        id: emptyMark
        readonly property bool missing: view.title.length > 0 && !LyricsStore.lookupPending
            && LyricsStore.lines.length === 0 && LyricsStore.plainLyrics.length === 0

        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 14
        anchors.bottomMargin: 16
        width: 35
        height: 23
        opacity: missing ? .46 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutQuad } }

        Repeater {
            model: 3

            Item {
                id: markStroke
                required property int index
                x: index * 6
                y: index * 7
                width: 21 - index * 3
                height: 7
                Rectangle {
                    width: parent.width
                    height: 1
                    y: 3
                    color: view.highlightColor
                }
                Rectangle {
                    width: 1
                    height: parent.height
                    x: markStroke.index % 2 === 0 ? 2 : markStroke.width - 3
                    color: view.highlightColor
                }
            }
        }
    }

    Text {
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        visible: view.title !== "" && LyricsStore.lines.length === 0 && LyricsStore.plainLyrics.length > 0
        text: LyricsStore.plainLyrics
        width: Math.min(420, view.width)
        maximumLineCount: 12
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignRight
        textFormat: Text.PlainText
        color: "#c0c0c0"
        font.family: view.fontFamily
        font.pixelSize: 14
        style: Text.Outline
        styleColor: Qt.rgba(0, 0, 0, 0.72)
    }
}
