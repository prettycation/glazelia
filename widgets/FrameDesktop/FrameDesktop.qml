pragma ComponentBehavior: Bound

import QtQuick
import Yasb.Bar
import "components"

Item {
    id: widget

    component Settings: QtObject {
        // Search public lyrics providers when no local LRC is available.
        property bool onlineLyrics: true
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
        active: widget.bar.Window.window !== null && widget.primary

        sourceComponent: DesktopOverlay {
            bar: widget.bar
            onlineLyrics: widget.settings.onlineLyrics
            fifthsPalette: widget.settings.fifthsPalette
            visible: true
        }
    }
}
