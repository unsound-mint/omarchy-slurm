pragma Singleton
import QtQuick
QtObject {
  property color warning: "orange"
  property color urgent: "red"
  property QtObject popups: QtObject { property color text: "white" }
}
