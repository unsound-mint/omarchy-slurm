import QtQuick
// Starts nothing. Tests call finishQuery() with the answer themselves.
QtObject {
  property var command: []
  property bool running: false
  property var stdout: null
  signal exited()
}
