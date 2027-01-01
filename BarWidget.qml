import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Slurm jobs of one cluster, read over ssh with squeue and sacct. If the cluster is
// only reachable over a VPN, name its network interface in the settings: then nothing
// touches ssh while that interface is missing. An `ip monitor link` process reports
// interface changes, so jobs show up again as soon as the VPN connects.
BarWidget {
  id: root
  moduleName: "unsound-mint.slurm"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property int maxJobs: 50
  // Most the cluster may send per refresh, about 10000 jobs.
  readonly property int maxBytes: 1048576
  // A name from ~/.ssh/config or user@host. Checked, since it becomes an ssh argument.
  readonly property string host: {
    var value = String(setting("host", "")).trim()
    return /^[A-Za-z0-9_][A-Za-z0-9_.@-]{0,99}$/.test(value) ? value : ""
  }
  readonly property string label: clean(setting("label", ""), 24) || host || "Slurm"
  readonly property string networkInterface: String(setting("networkInterface", "")).trim()
  // `omarchy bar set` stores plain values as strings, so "false" also means off.
  readonly property bool notifications: String(setting("notifications", true)) !== "false"
  readonly property int refreshIntervalSec: Math.max(30, Math.min(3600, parseInt(String(setting("refreshIntervalSec", 120)), 10) || 120))

  property bool popupOpen: false
  property bool netUp: false
  // The queue and the finished jobs come from two Slurm services that fail separately,
  // so each has its own state and the time of its last good answer.
  // reachable: the last query returned the queue. queryFailed: it did not. Neither is
  // set before the first answer or while the network interface is missing.
  property bool reachable: false
  property bool queryFailed: false
  property double updatedMs: 0
  // The last answer had the queue, but sacct failed. recentRaw keeps its last good answer.
  property bool historyFailed: false
  property double historyMs: 0
  property string queriedHost: ""
  property double nowMs: Date.now()

  // Raw `squeue` / `sacct` output. Tests set these with --set; "\n" written
  // literally in a --set value is read as a line break.
  property string jobsRaw: ""
  property string recentRaw: ""

  readonly property var queue: parseQueue(jobsRaw)
  // squeue lists pending jobs first. Running ones go first here, so that a long queue
  // does not push them off the list.
  readonly property var jobs: queue.filter(function(j) { return j.state !== "PENDING" })
    .concat(queue.filter(function(j) { return j.state === "PENDING" })).slice(0, maxJobs)
  readonly property var recent: parseFinished(recentRaw).slice(0, 5)
  readonly property int runningCount: queue.filter(function(j) { return j.state === "RUNNING" }).length
  readonly property int pendingCount: queue.filter(function(j) { return j.state === "PENDING" }).length
  readonly property bool busy: queryProc.running

  property string copiedId: ""
  // Finished jobs already reported, as id: end time, kept across restarts. Files from
  // 0.1.2 and older have true for the time. null until loaded or when there is no file
  // yet: then the first answer is only remembered.
  property var reported: null
  property bool reportedLoaded: false
  property var notifyQueue: []

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function close() { popupOpen = false }

  // ---- parsing: everything below treats remote text as hostile ----

  function clean(value, max) {
    return String(value).replace(/[\u0000-\u001f\u007f-\u009f​-‏‪-‮⁦-⁩]/g, "").trim().slice(0, max)
  }

  function lines(text) {
    return String(text).split(/\r?\n|\\n/)
  }

  function validId(id) { return /^[0-9A-Za-z_.\[\]%,+-]{1,24}$/.test(id) }

  function parseQueue(text) {
    var out = []
    var all = lines(text)
    for (var i = 0; i < all.length; i++) {
      var p = all[i].split("|")
      var n = p.length
      if (n < 7) continue
      var id = clean(p[0], 24)
      if (!validId(id)) continue
      var state = clean(p[n - 5], 20).toUpperCase()
      out.push({
        id: id,
        name: clean(p.slice(1, n - 5).join("|"), 48),
        state: /^[A-Z_]{1,20}$/.test(state) ? state : "UNKNOWN",
        elapsed: clean(p[n - 4], 16),
        limit: clean(p[n - 3], 16),
        reason: clean(p[n - 2], 40),
        partition: clean(p[n - 1], 24)
      })
    }
    return out
  }

  // sacct -X -P: JobID|JobName|State|Elapsed|End. Jobs that are over, newest first.
  function parseFinished(text) {
    var out = []
    var all = lines(text)
    for (var i = 0; i < all.length; i++) {
      var p = all[i].split("|")
      var n = p.length
      if (n < 5) continue
      var id = clean(p[0], 24)
      if (!validId(id)) continue
      var state = clean(p[n - 3], 40).split(" ")[0].toUpperCase()
      if (!/^[A-Z_]{1,20}$/.test(state) || state === "RUNNING" || state === "PENDING" || state === "REQUEUED" || state === "RESIZING") continue
      out.push({ id: id, name: clean(p.slice(1, n - 3).join("|"), 48), state: state, elapsed: clean(p[n - 2], 16), end: clean(p[n - 1], 24) })
    }
    out.sort(function(a, b) { return a.end < b.end ? 1 : (a.end > b.end ? -1 : 0) })
    return out
  }

  function stateColor(state) {
    // Not the accent: in a red theme that looks the same as a failed job.
    if (state === "RUNNING") return Commons.Color.popups.text
    if (state === "PENDING") return Commons.Color.warning
    if (state === "COMPLETED") return Qt.alpha(Commons.Color.popups.text, 0.6)
    return Commons.Color.urgent
  }

  // With the date unless it is today: an old answer can stay on screen for days.
  function timeText(ms) {
    var d = new Date(ms)
    var format = d.toDateString() === new Date(nowMs).toDateString() ? "HH:mm" : "d MMM HH:mm"
    return d.toLocaleString(Qt.locale(Commons.I18n.formatLocale), format)
  }

  function statusText() {
    if (host === "") return strings.t("setup")
    if (!netUp) return strings.t("offline").arg(networkInterface)
    if (!queryFailed) return strings.t("connecting").arg(label)
    return strings.t("unreachable").arg(host) + "\n" + strings.t("unreachable.check").arg(host)
  }

  function historyText() {
    if (!historyFailed) return strings.t("recent.empty")
    return strings.t("history.failed") + (notifications ? " " + strings.t("history.paused") : "")
      + "\n" + strings.t("history.check").arg(host)
  }

  function tooltip() {
    if (host === "") return strings.t("setup")
    if (!reachable) return strings.t(netUp && !queryFailed ? "connecting" : "tooltip.unreachable").arg(label)
    var text = jobs.length === 0 ? strings.t("tooltip.empty").arg(label)
      : strings.t("tooltip.counts").arg(label).arg(runningCount).arg(pendingCount)
    return historyFailed ? text + "\n" + strings.t("history.failed") : text
  }

  // ---- refresh ----

  function refresh() {
    if (host === "" || !netUp || queryProc.running) return
    queriedHost = host
    queryProc.running = true
    killTimer.restart()
  }

  // The remote command prints @@SACCT once squeue has succeeded, so without that line
  // ssh or squeue failed, or the queue was cut at maxBytes. @@OK and @@END follow only
  // when sacct succeeded and its whole answer arrived.
  function finishQuery(output) {
    killTimer.stop()
    // A query stopped because the host or the network changed says nothing about now.
    if (!netUp || queriedHost !== host) return
    nowMs = Date.now()
    var all = output.trim().split(/\r?\n/)
    var marker = all.indexOf("@@SACCT")
    if (marker < 0) {
      reachable = false
      queryFailed = true
      return
    }
    var complete = all.length >= marker + 3 && all[all.length - 1] === "@@END" && all[all.length - 2] === "@@OK"
    applyResult(all.slice(0, marker).join("\n"), complete ? all.slice(marker + 1, -2).join("\n") : null)
  }

  // recentText is null when sacct failed. That leaves the last finished jobs and the
  // memory of reported ones alone. An empty text is a user with no recent jobs, whose
  // next one has to be reported.
  function applyResult(queueText, recentText) {
    jobsRaw = queueText
    reachable = true
    queryFailed = false
    updatedMs = nowMs
    historyFailed = recentText === null
    if (historyFailed) return
    recentRaw = recentText
    historyMs = nowMs
    if (reportedLoaded) remember(parseFinished(recentText))
  }

  function remember(finished) {
    // A requeued job ends again under the same id, at another time.
    if (reported && notifications) announce(finished.filter(function(job) {
      var end = root.reported[job.id]
      return end !== true && end !== job.end
    }))
    // Jobs missing from this answer stay for a week, over twice what sacct is asked for.
    // Accounting that comes back with a partial list would otherwise have the rest
    // reported a second time.
    var ends = {}
    for (var id in reported)
      if (Date.parse(reported[id]) > nowMs - 7 * 86400000) ends[id] = reported[id]
    for (var i = 0; i < finished.length; i++) ends[finished[i].id] = finished[i].end
    if (JSON.stringify(ends) !== JSON.stringify(reported)) {
      reported = ends
      reportedFile.setText(JSON.stringify(ends) + "\n")
    }
  }

  // Reads from the cluster's own records, so short jobs and jobs that ended while the
  // VPN was down are reported too. Cancelled jobs are not: someone did that on purpose.
  function announce(finished) {
    var jobs = finished.filter(function(job) { return job.state !== "CANCELLED" })
    var line = function(job) { return job.name + (job.state === "COMPLETED" ? "" : " (" + job.state + ")") + ", " + job.elapsed }
    var failed = jobs.filter(function(job) { return job.state !== "COMPLETED" })
    if (jobs.length > 3) {
      var shown = failed.concat(jobs.filter(function(job) { return job.state === "COMPLETED" })).slice(0, 5)
      notify(strings.t("finished.many").arg(label).arg(jobs.length).arg(failed.length), shown.map(line).join("\n"))
      return
    }
    for (var i = jobs.length - 1; i >= 0; i--)
      notify(strings.t(jobs[i].state === "COMPLETED" ? "finished.title" : "failed.title").arg(label), line(jobs[i]))
  }

  FileView {
    id: reportedFile
    path: root.host === "" ? "" : Quickshell.env("HOME") + "/.local/state/omarchy/slurm-reported-" + root.host + ".json"
    atomicWrites: true
    printErrors: false
    onLoaded: {
      try { root.reported = JSON.parse(text()) } catch (error) { root.reported = null }
      root.reportedLoaded = true
    }
    onLoadFailed: root.reportedLoaded = true
  }

  function notify(title, body) {
    // Notifications can render markup, and job names come from the cluster.
    notifyQueue = notifyQueue.concat([[title, body.replace(/[<>&]/g, "")]]).slice(-10)
    drainNotify()
  }

  function drainNotify() {
    if (notifyProc.running || notifyQueue.length === 0) return
    var item = notifyQueue[0]
    notifyQueue = notifyQueue.slice(1)
    notifyProc.command = ["omarchy-notification-send", "--app-name", "Slurm", "-g", "󰒋", item[0], item[1]]
    notifyProc.running = true
  }

  function copyId(id) {
    if (!validId(id) || copyProc.running) return
    copyProc.command = ["wl-copy", "--", id]
    copyProc.running = true
    copiedId = id
    copiedTimer.restart()
  }

  onPopupOpenChanged: if (popupOpen) { nowMs = Date.now(); refresh() }

  onNetUpChanged: {
    if (netUp) settleTimer.restart()
    else {
      settleTimer.stop()
      killTimer.stop()
      if (queryProc.running) queryProc.running = false
      reachable = false
      queryFailed = false
    }
  }

  Component.onCompleted: checkNet()
  onNetworkInterfaceChanged: checkNet()
  onHostChanged: {
    queryProc.running = false
    reachable = false
    queryFailed = false
    historyFailed = false
    updatedMs = 0
    historyMs = 0
    jobsRaw = ""
    recentRaw = ""
    reported = null
    if (netUp) settleTimer.restart()
  }

  function checkNet() {
    if (netProc.running) { netPending = true; return }
    netPending = false
    netProc.running = true
  }
  property bool netPending: false

  Process {
    id: netProc
    command: ["ls", "/sys/class/net"]
    stdout: StdioCollector {
      onStreamFinished: root.netUp = root.networkInterface === "" || String(text).split("\n").indexOf(root.networkInterface) !== -1
    }
    onExited: if (root.netPending) Qt.callLater(root.checkNet)
  }

  Process {
    id: monitorProc
    running: true
    command: ["ip", "-o", "monitor", "link"]
    stdout: SplitParser { onRead: function(line) { root.checkNet() } }
    onExited: restartTimer.start()
  }

  Timer { id: restartTimer; interval: 5000; onTriggered: monitorProc.running = true }

  // A VPN adds its interface a moment before its routes work.
  Timer { id: settleTimer; interval: 2500; onTriggered: root.refresh() }

  Timer {
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: root.netUp
    onTriggered: root.refresh()
  }

  // Fixed argv, fixed remote command; nothing from remote output goes back
  // into a command line. If squeue fails nothing after it runs; sacct may be
  // missing and is allowed to fail, and gets 10 seconds so that a hanging database
  // does not hold up the queue. sh runs it, whatever the login shell there is.
  // StdioCollector keeps everything it is sent, so head cuts the answer before it
  // gets here. head is the process itself, not the end of a pipe, so stopping it
  // leaves no shell behind, and timeout ends an ssh that outlives it.
  Process {
    id: queryProc
    command: [
      "bash", "-c", "exec head -c \"$1\" < <(exec timeout 30 \"${@:2}\")", "slurm-query", String(root.maxBytes),
      "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=6",
      "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2", "--", root.host,
      "sh -c 'squeue --me -h -o \"%i|%j|%T|%M|%l|%R|%P\" || exit 3; echo @@SACCT; { timeout 10 sacct -X -n -P -S now-3days -o JobID,JobName,State,Elapsed,End 2>/dev/null && echo @@OK; } | tail -n 401; echo @@END'"
    ]
    stdout: StdioCollector {
      onStreamFinished: root.finishQuery(String(text))
    }
  }

  Timer { id: killTimer; interval: 30000; onTriggered: queryProc.running = false }

  Process {
    id: notifyProc
    onExited: root.drainNotify()
  }

  Process { id: copyProc }

  Timer { id: copiedTimer; interval: 1400; onTriggered: root.copiedId = "" }

  // ---- bar ----

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // md-server, then running▸pending
    text: "󰒋" + (root.reachable && root.jobs.length > 0
      ? " " + Commons.I18n.formatNumber(root.runningCount) + (root.pendingCount > 0 ? "▸" + Commons.I18n.formatNumber(root.pendingCount) : "")
      : "")
    dimmed: !root.reachable
    tooltipText: root.tooltip()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.refresh()
      else root.popupOpen = !root.popupOpen
    }
  }

  // ---- popup ----

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component JobRow: Item {
    id: row
    property var job
    property bool finished: false
    width: parent ? parent.width : 0
    height: rowColumn.implicitHeight + Style.space(10)
    readonly property bool copied: root.copiedId === job.id

    Rectangle {
      anchors.fill: parent
      radius: Style.cornerRadius
      color: Qt.alpha(Commons.Color.popups.text, rowMouse.containsMouse ? 0.08 : 0)
      Behavior on color { ColorAnimation { duration: Style.duration(120) } }
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.copyId(row.job.id)
    }

    Column {
      id: rowColumn
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: Style.space(8)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(2)

      Item {
        width: parent.width
        height: nameLabel.implicitHeight

        Rectangle {
          id: dot
          width: Style.space(7)
          height: width
          radius: width / 2
          anchors.verticalCenter: parent.verticalCenter
          color: root.stateColor(row.job.state)
        }
        Label {
          id: nameLabel
          anchors.left: dot.right
          anchors.leftMargin: Style.space(8)
          anchors.right: timeLabel.left
          anchors.rightMargin: Style.space(8)
          text: row.job.name !== "" ? row.job.name : row.job.id
          font.bold: true
        }
        Label {
          id: timeLabel
          anchors.right: parent.right
          color: Qt.alpha(Commons.Color.popups.text, 0.7)
          font.pixelSize: Style.font.bodySmall
          text: row.finished ? row.job.elapsed
            : row.job.state === "RUNNING" ? row.job.elapsed + " / " + row.job.limit
            : "≤ " + row.job.limit
        }
      }

      Item {
        width: parent.width
        height: metaLabel.implicitHeight

        Label {
          id: metaLabel
          anchors.left: parent.left
          anchors.leftMargin: dot.width + Style.space(8)
          anchors.right: stateLabel.left
          anchors.rightMargin: Style.space(8)
          color: Qt.alpha(Commons.Color.popups.text, 0.6)
          font.pixelSize: Style.font.bodySmall
          text: row.copied ? strings.t("copied")
            : row.finished ? row.job.id
            : row.job.id + " · " + row.job.partition + (row.job.state === "PENDING" ? " · " + row.job.reason : "")
        }
        Label {
          id: stateLabel
          anchors.right: parent.right
          color: root.stateColor(row.job.state)
          font.pixelSize: Style.font.bodySmall
          text: row.job.state
        }
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    // A long queue does not fit on the screen.
    Flickable {
      anchors.fill: parent
      // Room for the button's border, which clip would cut.
      anchors.rightMargin: -2
      contentHeight: column.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      interactive: contentHeight > height
      clip: true

      Column {
        id: column
        width: parent.width - 2
        spacing: Style.space(8)

        Item {
          width: parent.width
          height: titleLabel.implicitHeight
          Label {
            id: titleLabel
            text: root.label
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }
          Label {
            anchors.right: parent.right
            anchors.baseline: titleLabel.baseline
            color: Qt.alpha(Commons.Color.popups.text, 0.6)
            font.pixelSize: Style.font.bodySmall
            text: root.updatedMs > 0 ? strings.t("updated").arg(root.timeText(root.updatedMs)) : strings.t("never")
          }
        }

        Label {
          visible: !root.reachable
          width: parent.width
          elide: Text.ElideNone
          wrapMode: Text.WordWrap
          color: Commons.Color.warning
          text: root.statusText()
        }

        Label {
          visible: root.reachable && root.jobs.length === 0
          width: parent.width
          color: Qt.alpha(Commons.Color.popups.text, 0.6)
          text: strings.t("empty")
        }

        Column {
          visible: root.reachable && root.jobs.length > 0
          width: parent.width
          Repeater {
            model: root.reachable ? root.jobs : []
            delegate: JobRow { job: modelData }
          }
        }

        // Finished jobs do not change, so the last known ones stay on screen with their
        // time when sacct or the whole cluster stops answering. The queue does not.
        Item {
          visible: root.reachable || root.recent.length > 0
          width: parent.width
          height: recentLabel.implicitHeight
          Label {
            id: recentLabel
            topPadding: Style.space(4)
            color: Qt.alpha(Commons.Color.popups.text, 0.6)
            font.pixelSize: Style.font.bodySmall
            text: strings.t("recent")
          }
          Label {
            visible: root.historyMs > 0 && (root.historyFailed || !root.reachable)
            anchors.right: parent.right
            anchors.baseline: recentLabel.baseline
            color: Qt.alpha(Commons.Color.popups.text, 0.6)
            font.pixelSize: Style.font.bodySmall
            text: strings.t("updated").arg(root.timeText(root.historyMs))
          }
        }

        Label {
          visible: root.reachable && (root.historyFailed || root.recent.length === 0)
          width: parent.width
          elide: Text.ElideNone
          wrapMode: Text.WordWrap
          color: root.historyFailed ? Commons.Color.warning : Qt.alpha(Commons.Color.popups.text, 0.6)
          text: root.historyText()
        }

        Column {
          visible: root.recent.length > 0
          width: parent.width
          Repeater {
            model: root.recent
            delegate: JobRow { job: modelData; finished: true }
          }
        }

        Item {
          width: parent.width
          height: refreshButton.implicitHeight
          Label {
            anchors.left: parent.left
            anchors.right: refreshButton.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            color: Qt.alpha(Commons.Color.popups.text, 0.5)
            font.pixelSize: Style.font.bodySmall
            visible: root.recent.length > 0 || root.reachable && root.jobs.length > 0
            text: strings.t("copyHint")
          }
          Button {
            id: refreshButton
            anchors.right: parent.right
            bordered: true
            enabled: root.host !== "" && root.netUp && !root.busy
            text: root.busy ? strings.t("refreshing") : strings.t("refresh")
            onClicked: root.refresh()
          }
        }
      }
    }
  }
}
