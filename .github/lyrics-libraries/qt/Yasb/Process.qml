import QtQuick

QtObject {
    property var command
    property string format
    property int timeout
    property bool running: false
    property var data
    signal finished()
    signal failed()
    function run() { failed() }
    function kill() { running = false }
}
