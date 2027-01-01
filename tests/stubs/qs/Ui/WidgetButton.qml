import QtQuick
Item {
  property var bar: null
  property string text: ""
  property bool dimmed: false
  property string tooltipText: ""
  signal pressed(int button)
}
