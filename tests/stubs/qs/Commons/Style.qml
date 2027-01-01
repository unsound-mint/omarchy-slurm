pragma Singleton
import QtQuick
QtObject {
  property int cornerRadius: 0
  property QtObject font: QtObject {
    property string family: "monospace"
    property int body: 13
    property int bodySmall: 11
    property int subtitle: 15
  }
  function space(value) { return value }
  function duration(value) { return 0 }
}
