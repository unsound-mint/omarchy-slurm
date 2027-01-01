import QtQuick
Item {
  property var anchorItem: null
  property var bar: null
  property var owner: null
  property bool open: false
  property int contentWidth: 0
  property int contentHeight: 0
  function fittedContentWidth(value) { return value }
  function fittedContentHeight(value) { return value }
  width: contentWidth
  height: contentHeight
}
