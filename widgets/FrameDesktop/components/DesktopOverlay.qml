pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import Yasb
import Yasb.Bar

// The preset's coordinates use a 1920 x 1080 reference canvas.
Window {
    id: desktop

    required property BarBase bar
    required property bool onlineLyrics
    required property var fifthsPalette

    readonly property var fonts: Qt.fontFamilies()
    readonly property string faceFont: fonts.includes("0xProto Nerd Font") ? "0xProto Nerd Font"
        : fonts.includes("Cascadia Mono") ? "Cascadia Mono" : bar.theme.bar.font.family
    readonly property string gaugeIcons: fonts.includes("0xProto Nerd Font") ? "0xProto Nerd Font"
        : fonts.includes("JetBrainsMono NF") ? "JetBrainsMono NF" : bar.theme.bar.iconFont.family

    function metricIcon(nerd: int, fluent: int): string {
        const hasNerdFont = gaugeIcons === "0xProto Nerd Font" || gaugeIcons === "JetBrainsMono NF"
            || gaugeIcons.includes("Nerd Font")
        return String.fromCodePoint(hasNerdFont ? nerd : fluent)
    }
    property date now: new Date()
    readonly property real scaleFactor: Math.min(width / 1920, height / 1080)
    readonly property real displayDpr: Math.max(1, bar.Screen.devicePixelRatio)
    readonly property size availableDesktop: Qt.size(bar.Screen.desktopAvailableWidth,
                                                      bar.Screen.desktopAvailableHeight)
    readonly property var hostWindow: bar.Window.window
    readonly property real topInset: (workArea.data?.top ??
        (bar.edge === "top" && hostWindow?.visible ? Math.max(0, hostWindow.y + hostWindow.height - y) * displayDpr : 0)) / displayDpr
    readonly property real rightInset: Math.max(0, (workArea.data?.right ?? 0) / displayDpr)
    readonly property real bottomInset: Math.max(0, (workArea.data?.bottom ?? 0) / displayDpr)

    transientParent: null
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnBottomHint
        | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    x: bar.Screen.virtualX
    y: bar.Screen.virtualY
    width: Math.max(1, bar.Screen.width)
    height: Math.max(1, bar.Screen.height)
    title: "Dark Planet desktop widgets"

    onAvailableDesktopChanged: workAreaRefresh.restart()
    onDisplayDprChanged: workAreaRefresh.restart()
    onVisibleChanged: if (visible) workAreaRefresh.restart()

    Timer {
        id: workAreaRefresh
        interval: 150
        onTriggered: if (desktop.visible) workArea.run()
    }

    Process {
        id: workArea
        readonly property string script: decodeURIComponent(Qt.resolvedUrl("../scripts/screen_work_area.py").toString().replace(/^file:\/\/\//, ""))
        command: ["python.exe", "-I", script]
        format: "json"
        timeout: 3000
    }

    Timer {
        interval: 1000
        repeat: true
        running: desktop.visible
        onTriggered: desktop.now = new Date()
    }

    NowPlaying { id: player; positionInterval: 50 }
    CpuMonitor { id: processor; updateInterval: 2000 }
    MemoryMonitor { id: memory; updateInterval: 2000 }
    GpuMonitor { id: graphics; updateInterval: 4000 }

    component Readout: Text {
        color: desktop.bar.theme.colors.text
        font.family: desktop.faceFont
        font.weight: Font.DemiBold
        style: Text.Outline
        styleColor: Qt.rgba(0, 0, 0, 0.6)
    }

    Item {
        width: 1920
        height: 1080
        scale: desktop.scaleFactor
        transformOrigin: Item.TopLeft
        x: Math.round((desktop.width - width * scale) / 2)
        y: Math.round((desktop.height - height * scale) / 2)

        Column {
            x: 48
            y: 54
            spacing: -7
            Readout {
                text: Qt.formatTime(desktop.now, "HH:mm")
                font.pixelSize: 91
                font.weight: Font.Black
            }
            Readout {
                text: Qt.formatDate(desktop.now, "dddd, MMMM d")
                font.pixelSize: 22
                color: desktop.bar.theme.colors.textSecondary
            }
        }

        // The preset's faint snake sits behind the circular meters.
        Canvas {
            x: 31
            y: 325
            width: 679
            height: 382
            opacity: 0.13
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.strokeStyle = desktop.bar.theme.colors.text
                ctx.lineWidth = 8
                ctx.lineJoin = "round"
                ctx.lineCap = "round"
                ctx.beginPath()
                ctx.moveTo(116, 299)
                ctx.lineTo(116, 116)
                ctx.lineTo(435, 116)
                ctx.lineTo(435, 245)
                ctx.lineTo(561, 245)
                ctx.stroke()
            }
        }

        DesktopGauge {
            x: 346; y: 299
            width: 151; height: 126
            label: "CPU"
            icon: desktop.metricIcon(0xF035B, 0xE950)
            fontFamily: desktop.faceFont
            iconFamily: desktop.gaugeIcons
            accent: Qt.lighter("#d0d0d0", 1.35)
            value: processor.data.percent.total
        }
        DesktopGauge {
            x: 200; y: 453
            width: 146; height: 132
            label: "RAM"
            icon: desktop.metricIcon(0xF035C, 0xE964)
            fontFamily: desktop.faceFont
            iconFamily: desktop.gaugeIcons
            accent: Qt.lighter("#d0d0d0", 1.15)
            value: memory.data.virtual.percent
            auxiliary: memory.data.virtual.used / (1024 ** 3)
            decimals: 1
            unit: "G"
        }
        DesktopGauge {
            x: 332; y: 598
            width: 166; height: 135
            label: "Temp"
            icon: desktop.metricIcon(0xF050F, 0xE9CA)
            fontFamily: desktop.faceFont
            iconFamily: desktop.gaugeIcons
            accent: "#d0d0d0"
            value: graphics.available && graphics.data.temp > 0 ? graphics.data.temp : -1
            unit: "°"
        }
    }

    FifthsVisualizer {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: desktop.topInset
        width: Math.min(325 * desktop.scaleFactor, parent.width * 0.35)
        height: width
        colors: desktop.fifthsPalette
    }

    Item {
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        anchors.bottomMargin: desktop.bottomInset
        anchors.rightMargin: desktop.rightInset
        width: lyrics.width * lyrics.scale
        height: lyrics.height * lyrics.scale

        DesktopLyrics {
            id: lyrics
            width: 870
            height: 480
            scale: desktop.scaleFactor
            transformOrigin: Item.TopLeft
            title: player.available ? player.title : ""
            artist: player.artist
            duration: player.duration
            position: player.position
            playing: player.playing
            fontFamily: desktop.fonts.includes("Noto Serif JP") ? "Noto Serif JP"
                : desktop.fonts.includes("Yu Mincho") ? "Yu Mincho" : desktop.faceFont
            highlightColor: "#ffc23d"
            fetchOnline: desktop.onlineLyrics
        }
    }
}
