pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb

QtObject {
    id: store

    property var consumers: ({})
    readonly property bool desktopActive: Object.values(consumers).some(c => c.desktop && c.visible)
    readonly property bool dashboardActive: Object.values(consumers).some(c => !c.desktop && c.visible)

    readonly property bool performanceActive: Object.values(consumers).some(c => c.performance && c.visible)

    function demand(key: string, desktop: bool, visible: bool, performance: bool) {
        const next = Object.assign({}, consumers)
        next[key] = { desktop, visible, performance }
        consumers = next
    }
    function release(key: string) {
        const next = Object.assign({}, consumers)
        delete next[key]
        consumers = next
    }

    readonly property Loader metrics: Loader {
        active: store.desktopActive || store.dashboardActive
        sourceComponent: QtObject {
            readonly property CpuMonitor cpu: CpuMonitor {
                updateInterval: store.dashboardActive ? 1000 : 2000
            }
            readonly property MemoryMonitor memory: MemoryMonitor { updateInterval: 2000 }
            readonly property GpuMonitor gpu: GpuMonitor {
                updateInterval: store.dashboardActive ? 2000 : 4000
            }
        }
    }
    // Native samples are per volume. Only query the slower Windows disk mapping and
    // health once a minute, and only while at least one performance page is open.
    readonly property Loader disk: Loader {
        active: store.performanceActive
        sourceComponent: DiskMonitor {}
    }
    readonly property Process topology: Process {
        command: [(Environment.value("SystemRoot") || "C:/Windows") + "/System32/WindowsPowerShell/v1.0/powershell.exe",
            "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
            decodeURIComponent(Qt.resolvedUrl("../FrameDashboard/drives.ps1").toString().replace("file:///", ""))]
        format: "json"
        interval: 60000
        timeout: 20000
        active: store.performanceActive
    }
    readonly property Loader network: Loader {
        active: store.dashboardActive
        sourceComponent: NetworkTrafficMonitor {}
    }
    readonly property var cpu: metrics.item?.cpu ?? null
    readonly property var memory: metrics.item?.memory ?? null
    readonly property var gpu: metrics.item?.gpu ?? null
    readonly property var item: metrics.item ? ({
        cpu: store.cpu, memory: store.memory, gpu: store.gpu, network: network.item
    }) : null
}
