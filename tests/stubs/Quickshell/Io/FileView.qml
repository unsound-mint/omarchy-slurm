import QtQuick
QtObject {
  property string path: ""
  property bool atomicWrites: false
  property bool printErrors: true
  property string content: ""
  signal loaded()
  signal loadFailed()
  function text() { return content }
  function setText(value) { content = value }
}
