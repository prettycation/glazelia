pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

// The guide's Workspaces settings: the pills
ColumnLayout {
    id: workspaces

    // The guide (FrameWelcome): its colours, checks and functions
    required property var guide

    component Setting: SettingCard {
        guide: workspaces.guide
    }

    spacing: 8

    Setting {
        title: qsTr("Window manager")
        description: qsTr("Auto detects the connected manager; GlazeWM takes priority if both connect. Never start both together.")
        key: "windowManager"
        options: [{id: "auto", name: qsTr("Auto")}, {id: "glazewm", name: "GlazeWM"}, {id: "wiri", name: "Wiri"}]
    }
    Setting {
        title: qsTr("Window icons")
        description: qsTr("The active workspace's pill shows the icons of its windows.")
        key: "workspaceIcons"
    }
    Setting {
        title: qsTr("Hide empty workspaces")
        description: qsTr("Only workspaces with windows, and the active one, get a pill.")
        key: "hideEmptyWorkspaces"
    }
    Setting {
        title: qsTr("Virtual desktops")
        description: qsTr("While no selected window manager is connected, the pills show Windows' virtual desktops; off shows nothing.")
        key: "virtualDesktops"
    }
}
