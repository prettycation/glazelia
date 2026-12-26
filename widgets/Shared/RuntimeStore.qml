pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Yasb

QtObject {
    id: store

    property bool checked: false
    property bool pythonAvailable: false

    function check() {
        if (!checked && !probe.running)
            probe.run()
    }

    readonly property Process probe: Process {
        command: ["python.exe", "-I", "-c", "import sys; print('glazelia-python' if sys.version_info >= (3, 10) else '')"]
        timeout: 3000
        onFinished: {
            store.pythonAvailable = output.trim() === "glazelia-python"
            store.checked = true
        }
        onFailed: {
            store.pythonAvailable = false
            store.checked = true
        }
    }
}
