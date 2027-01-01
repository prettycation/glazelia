pragma Singleton
import QtQuick

QtObject {
    function exists(path) { return false }
    function read(path) { return "" }
}
