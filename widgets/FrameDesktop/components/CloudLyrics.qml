pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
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
        readonly property int direction: rowIndex % 2 === 0 ? -1 : 1
        readonly property real start: tokens[0].start
        readonly property real end: tokens[tokens.length - 1].end
        readonly property real entrance: scene.ramp((scene.position - start + .15) / .19)
        readonly property real railReveal: scene.ramp((scene.position - start + .15) / .34)
        readonly property real tail: scene.ramp((scene.position - end) / .38)
        readonly property int pixelSize: Math.round(Math.min(76, 255 / rowCount)
            * (rowIndex % 3 === 0 ? .96 : rowIndex % 3 === 1 ? 1.15 : .87))
        readonly property real rightOffset: direction > 0 || rowCount === 1 ? 16 : 62 + (rowIndex * 13 % 32)
        readonly property real fit: Math.max(0, Math.min(1, (width - rightOffset - 22)
            / Math.max(1, words.implicitWidth)))

        height: Math.max(pixelSize * 1.25, 25)
        opacity: entrance
        visible: opacity > 0

        Item {
            id: content
            width: words.implicitWidth * phrase.fit
            height: words.height * phrase.fit
            x: parent.width - width - phrase.rightOffset - (1 - phrase.entrance) * 28
            transformOrigin: Item.Right
            anchors.verticalCenter: parent.verticalCenter
            scale: .86 + .14 * phrase.entrance
            rotation: -phrase.direction * phrase.tail * 1.4

            Item {
                id: rail
                width: content.width + 32
                height: 22
                x: -16
                y: content.height - 12
                property color ink: Qt.rgba(
                    scene.highlightColor.r + (.82 - scene.highlightColor.r) * phrase.tail,
                    scene.highlightColor.g + (.84 - scene.highlightColor.g) * phrase.tail,
                    scene.highlightColor.b + (.91 - scene.highlightColor.b) * phrase.tail,
                    .84 - .56 * phrase.tail)
                Rectangle {
                    width: rail.width * phrase.railReveal
                    height: 1
                    y: (rail.height - height) / 2
                    x: phrase.direction < 0 ? 0 : rail.width - width
                    color: rail.ink
                }
                Rectangle {
                    width: 1
                    height: rail.height * phrase.railReveal
                    x: phrase.direction < 0 ? 7 : rail.width - 8
                    anchors.verticalCenter: parent.verticalCenter
                    color: rail.ink
                }
            }

            Row {
                id: words
                scale: phrase.fit
                transformOrigin: Item.TopLeft
                Repeater {
                    model: phrase.tokens

                    Item {
                        id: word
                        required property int index
                        required property var modelData
                        readonly property real age: scene.position - modelData.start
                        readonly property real unitDuration: Math.max(.04, modelData.end - modelData.start)
                        readonly property real attack: modelData.estimated ? Math.min(.13, unitDuration * .6) : .13
                        readonly property real decay: modelData.estimated ? Math.min(.36, unitDuration * 1.2) : .36
                        readonly property real colorMix: scene.ramp(age / attack) * (1 - release)
                        readonly property real release: scene.ramp((scene.position - modelData.end) / decay)
                        readonly property real enter: scene.ramp((age + .15) / .18)
                        readonly property real weight: enter * (1 - release)
                        width: metrics.advanceWidth(modelData.text) + (modelData.joined ? 0 : 4)
                        height: ink.height
                        opacity: enter * (1 - .14 * release)
                        visible: opacity > 0
                        transformOrigin: index === phrase.tokens.length - 1 ? Item.Right : Item.Center
                        scale: .72 + .28 * enter + .31 * weight
                        rotation: (index % 2 ? 1 : -1) * (10 * (1 - enter) + 3 * release)
                        transform: Translate { y: (1 - word.enter) * 16 - word.weight * 3 }

                        FontMetrics { id: metrics; font: ink.font }
                        // Draw a gradient instead of allocating a texture and blur pass per word.
                        Loader {
                            id: halo
                            anchors.centerIn: parent
                            width: word.width + 6
                            height: word.height * .82
                            active: word.visible && word.age >= 0 && word.release < .98
                            opacity: word.colorMix
                            sourceComponent: Shape {
                                ShapePath {
                                    strokeWidth: 0
                                    strokeColor: "transparent"
                                    fillGradient: RadialGradient {
                                        centerX: 50
                                        centerY: 50
                                        centerRadius: 50
                                        focalX: 50
                                        focalY: 50
                                        GradientStop {
                                            position: 0
                                            color: Qt.rgba(scene.highlightColor.r, scene.highlightColor.g,
                                                           scene.highlightColor.b, .20)
                                        }
                                        GradientStop {
                                            position: .43
                                            color: Qt.rgba(scene.highlightColor.r, scene.highlightColor.g,
                                                           scene.highlightColor.b, .045)
                                        }
                                        GradientStop {
                                            position: 1
                                            color: Qt.rgba(scene.highlightColor.r, scene.highlightColor.g,
                                                           scene.highlightColor.b, 0)
                                        }
                                    }
                                    PathRectangle { x: 0; y: 0; width: 100; height: 100 }
                                }
                                transform: Scale { xScale: halo.width / 100; yScale: halo.height / 100 }
                            }
                        }
                        Text {
                            id: ink
                            textFormat: Text.PlainText
                            text: word.modelData.text
                            font.family: scene.fontFamily
                            font.pixelSize: phrase.pixelSize
                            font.weight: Font.Bold
                            color: Qt.rgba(.914 + (scene.highlightColor.r - .914) * word.colorMix,
                                           .918 + (scene.highlightColor.g - .918) * word.colorMix,
                                           .945 + (scene.highlightColor.b - .945) * word.colorMix, 1)
                            style: Text.Outline
                            styleColor: "#650c111c"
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
            readonly property real fade: line ? scene.ramp((scene.position - line.fadeStart) / .25) : 1

            anchors.fill: parent
            opacity: 1 - fade
            scale: 1 + fade * .06
            visible: line !== null && opacity > 0
            z: -index

            Column {
                width: parent.width
                anchors.right: parent.right
                y: Math.max(10, Math.min(parent.height - height - 24, (parent.height - height) * .66)) - sheet.fade * 12
                spacing: 9
                Repeater {
                    model: sheet.visible ? (sheet.line?.rows ?? []) : []
                    Phrase {
                        required property int index
                        required property var modelData
                        width: parent.width
                        tokens: modelData
                        rowIndex: index
                        rowCount: sheet.line?.rows.length ?? 1
                    }
                }
            }
        }
    }
}
