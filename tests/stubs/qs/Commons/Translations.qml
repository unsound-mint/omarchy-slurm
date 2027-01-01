import QtQuick
QtObject {
  property var directory: ""
  readonly property var strings: {
    var request = new XMLHttpRequest()
    request.open("GET", directory + "/en.json", false)
    request.send()
    return JSON.parse(request.responseText)
  }
  function t(key) { return strings[key] || key }
}
