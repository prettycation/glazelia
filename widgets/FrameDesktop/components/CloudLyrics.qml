pragma ComponentBehavior: Bound

import QtQuick
import "CloudLyricsLayout.js" as Layout

Item {
    id: scene

    required property var lines
    required property real position
    required property real duration
    required property string fontFamily
    required property color highlightColor

    readonly property var score: Layout.layout(lines ?? [], duration)
    readonly property int current: Layout.currentIndex(score, position)

    function ramp(value: real): real {
        const t = Math.max(0, Math.min(1, value))
        return t * t * (3 - 2 * t)
    }

    component Phrase: Item {
        id: phrase
        required property var tokens
        required property int rowIndex
        required property int rowCount
        readonly property bool guidesOnLeft: rowIndex % 2 === 0
        readonly property real indent: 28 + (rowIndex % 3) * 26
        readonly property real entrance: scene.ramp((scene.position - tokens[0].start + .15) / .18)
        readonly property bool sung: scene.position >= tokens[tokens.length - 1].end
        readonly property int pixelSize: Math.round(Math.min(48, 255 / rowCount))
        readonly property real fit: Math.max(0, Math.min(1, (width - indent - 36) / Math.max(1, words.implicitWidth)))

        height: Math.max(pixelSize * 1.42, 24)
        opacity: entrance * (sung ? .76 : 1)
        visible: opacity > 0
        transform: Translate { x: (phrase.guidesOnLeft ? -1 : 1) * (1 - phrase.entrance) * 20 }

        Item {
            id: content
            width: words.implicitWidth * phrase.fit
            height: words.height * phrase.fit
            anchors.right: parent.right
            anchors.rightMargin: phrase.indent
            anchors.verticalCenter: parent.verticalCenter

            Rectangle {
                width: 1
                height: content.height * .82 * phrase.entrance
                anchors.bottom: content.bottom
                x: phrase.guidesOnLeft ? -11 : content.width + 10
                color: scene.highlightColor
                opacity: .55
            }
            Rectangle {
                width: 9 * phrase.entrance
                height: 1
                anchors.bottom: content.bottom
                x: phrase.guidesOnLeft ? -11 : content.width + 2
                color: scene.highlightColor
                opacity: .55
            }

            Row {
                id: words
                scale: phrase.fit
                transformOrigin: Item.TopLeft
                Repeater {
                    model: phrase.tokens

                    Item {
                        id: word
                        required property var modelData
                        width: metrics.advanceWidth(modelData.text)
                        height: base.height
                        readonly property real sweep: Layout.sweep(modelData, scene.position, edges)
                        readonly property var edges: {
                            let text = ""
                            const boundaries = [0]
                            for (const letter of modelData.letters) {
                                text += letter
                                boundaries.push(metrics.advanceWidth(text))
                            }
                            return boundaries
                        }

                        FontMetrics { id: metrics; font: base.font }
                        Text {
                            id: base
                            textFormat: Text.PlainText
                            text: word.modelData.text
                            font.family: scene.fontFamily
                            font.pixelSize: phrase.pixelSize
                            font.weight: Font.DemiBold
                            color: "#ccd1dc"
                            style: Text.Outline
                            styleColor: "#800d1018"
                        }
                        Item {
                            width: Math.min(word.width, word.sweep)
                            height: word.height
                            visible: width > 0
                            clip: true
                            Text {
                                textFormat: Text.PlainText
                                text: base.text
                                font: base.font
                                color: scene.highlightColor
                                style: base.style
                                styleColor: base.styleColor
                            }
                        }
                    }
                }
            }
        }
    }

    Repeater {
        model: 2

        Item {
            id: sheet
            required property int index
            readonly property int lineIndex: scene.current - index
            readonly property var line: scene.score[lineIndex] ?? null
            readonly property real fadeStart: {
                if (!line)
                    return 0
                const next = scene.score[lineIndex + 1]
                return Math.min(line.end + .55, next ? next.start - .14 : Infinity)
            }
            readonly property real fade: line ? scene.ramp((scene.position - fadeStart) / .25) : 1

            anchors.fill: parent
            opacity: 1 - fade
            visible: line !== null && opacity > 0
            z: -index

            Column {
                width: parent.width
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 36 + sheet.fade * 16
                spacing: 3
                Repeater {
                    model: sheet.visible ? sheet.line.rows : []
                    Phrase {
                        required property int index
                        required property var modelData
                        width: parent.width
                        tokens: modelData
                        rowIndex: index
                        rowCount: sheet.line.rows.length
                    }
                }
            }
        }
    }
}
