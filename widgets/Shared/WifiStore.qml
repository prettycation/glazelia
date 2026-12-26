pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb

QtObject {
    id: store

    property int nextToken: 0
    property var consumers: ({})
    readonly property WifiNetworks wifi: WifiNetworks {
        watching: Object.keys(store.consumers).length > 0
    }

    // Each loaded panel (including panels on other screens) owns its own token.
    function acquire(): int {
        const token = ++nextToken
        const next = Object.assign({}, consumers)
        next[token] = true
        consumers = next
        return token
    }

    function release(token: int) {
        if (!(token in consumers))
            return
        const next = Object.assign({}, consumers)
        delete next[token]
        consumers = next
    }
}
