pragma ComponentBehavior: Bound

import QtQuick

Item {
    id: gauge

    required property string label
    required property string icon
    required property color accent
    required property string fontFamily
    required property string iconFamily
    required property real value
    property real auxiliary: value
    property string unit: "%"
    property int decimals: 0

    readonly property real diameter: Math.min(width, height)
    property real shownValue: Math.max(0, Math.min(100, value))
    property real shownAuxiliary: Math.max(0, auxiliary)

    Behavior on shownValue { NumberAnimation { duration: 800; easing.type: Easing.OutQuint } }
    Behavior on shownAuxiliary { NumberAnimation { duration: 800; easing.type: Easing.OutQuint } }
    onShownValueChanged: ring.requestPaint()

    Canvas {
        id: ring
        anchors.centerIn: parent
        width: gauge.diameter
        height: width

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const center = width / 2
            const stroke = width * 8 / 130
            const amplitude = stroke * 0.35
            const radius = center - 1 - amplitude - stroke / 2
            function trace(fraction, color) {
                const steps = Math.max(1, Math.ceil(144 * fraction))
                ctx.strokeStyle = color
                ctx.beginPath()
                for (let step = 0; step <= steps; step++) {
                    const phase = step / steps * Math.PI * 2 * fraction
                    const distance = radius + amplitude * Math.sin(phase * 12)
                    const angle = phase - Math.PI / 2
                    const x = center + distance * Math.cos(angle)
                    const y = center + distance * Math.sin(angle)
                    if (step === 0)
                        ctx.moveTo(x, y)
                    else
                        ctx.lineTo(x, y)
                }
                ctx.stroke()
            }
            ctx.lineWidth = stroke
            ctx.lineCap = "round"
            ctx.lineJoin = "round"
            trace(1, "#1a1a1a")
            if (gauge.shownValue > 0)
                trace(gauge.shownValue / 100, gauge.accent)
        }
    }

    Column {
        anchors.centerIn: parent
        spacing: 2

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: gauge.icon
            font.family: gauge.iconFamily
            font.pixelSize: Math.round(gauge.diameter * 0.16)
            color: "#a0a0a0"
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: gauge.value >= 0 ? gauge.shownAuxiliary.toFixed(gauge.decimals) + gauge.unit : "—"
            font.family: gauge.fontFamily
            font.pixelSize: Math.round(gauge.diameter * 0.22)
            font.weight: Font.Black
            color: "#ffffff"
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: gauge.label
            font.family: gauge.fontFamily
            font.pixelSize: Math.round(gauge.diameter * 0.095)
            font.weight: Font.DemiBold
            color: "#a0a0a0"
        }
    }
}
