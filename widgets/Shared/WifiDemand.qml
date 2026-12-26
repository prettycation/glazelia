pragma ComponentBehavior: Bound

import QtQuick

QtObject {
    id: demand

    property bool active: false
    property int token: 0

    function sync() {
        if (active && !token)
            token = WifiStore.acquire()
        else if (!active && token) {
            WifiStore.release(token)
            token = 0
        }
    }

    onActiveChanged: sync()
    Component.onCompleted: sync()
    Component.onDestruction: if (token) WifiStore.release(token)
}
