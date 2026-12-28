pragma ComponentBehavior: Bound

import QtQuick
import Yasb.Bar
import "components"
import "../Shared"

Item {
    id: widget

    component Settings: QtObject {
        property bool showClock: true
        property bool showMeters: true
        property bool showFifths: true
        property bool showLyrics: true
        property var fifthsPalette: ({
            reference: "#ffffff",
            harmonic: "#ffffff",
            fill: "#ffffff",
            node: "#ffffff",
            outer: "#ffffff",
            beat: "#ffffff",
            label: "#ffffff"
        })
    }

    required property BarBase bar
    readonly property bool primary: Qt.application.screens.length > 0
        && Qt.application.screens[0].name === bar.screenName
    readonly property Settings settings: Settings {}
    // The desktop window needs a bar for its screen and theme, but takes no space in the slot.
    implicitWidth: 0
    implicitHeight: 0

    Loader {
        id: overlayLoader
        active: widget.bar.Window.window !== null && widget.primary

        sourceComponent: DesktopOverlay {
            bar: widget.bar
            showClock: widget.settings.showClock
            showMeters: widget.settings.showMeters
            showFifths: widget.settings.showFifths
            showLyrics: widget.settings.showLyrics
            fifthsPalette: widget.settings.fifthsPalette
            visible: !WindowManagerStore.overviewOpen && (widget.bar.Window.window?.visible ?? false)
        }
    }
}
