import QtQuick
import QtTest
import ".." as Plugin

// Each answer is what the remote command prints in that state. run.sh checks that it does.
TestCase {
  id: test
  name: "Accounting"
  when: windowShown
  width: 400
  height: 800
  visible: true

  readonly property string queueLine: "200|train|RUNNING|1:00|2:00:00|node1|gpu\n"

  Component { id: widgetComponent; Plugin.BarWidget { settings: ({ host: "cluster" }) } }
  property var w: null
  property var sent: []

  function day(offset) { return new Date(Date.now() - offset * 86400000).toISOString().slice(0, 19) }
  function job(id, state, end) { return id + "|job" + id + "|" + state + "|00:10:00|" + end + "\n" }
  function ok(finished) { return queueLine + "@@SACCT\n" + finished + "@@OK\n@@END\n" }
  function failed(partial) { return queueLine + "@@SACCT\n" + (partial || "") + "@@END\n" }

  function answer(text) {
    w.queriedHost = w.host
    w.finishQuery(text)
    var sender = process("omarchy-notification-send")
    while (sender && sender.running) {
      sent = sent.concat([sender.command[sender.command.length - 1]])
      sender.running = false
      sender.exited()
    }
  }

  function process(program) {
    for (var i = 0; i < w.data.length; i++)
      if (w.data[i].command && w.data[i].command[0] === program) return w.data[i]
    return null
  }

  // Texts on screen, top to bottom.
  function shown() {
    var out = []
    var walk = function(item) {
      if (!item.visible) return
      if (item.textFormat !== undefined && item.text !== "") out.push(item.text)
      for (var i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(w)
    return out.join("\n")
  }
  function verifyShown(text) { verify(shown().indexOf(text) >= 0, "expected '" + text + "' in:\n" + shown()) }
  function verifyHidden(text) { verify(shown().indexOf(text) < 0, "unexpected '" + text + "' in:\n" + shown()) }

  function init() {
    sent = []
    w = createTemporaryObject(widgetComponent, test)
    verify(w)
    w.netUp = true
    w.reportedLoaded = true
  }

  // run.sh runs these arguments against fake ssh, squeue and sacct.
  function test_query_command() {
    var command = process("bash").command
    for (var i = 0; i < command.length; i++) console.log("ARG " + command[i])
  }

  function test_empty_history() {
    answer(ok(""))
    verify(w.reachable && !w.historyFailed)
    verifyShown("train")
    verifyShown("No jobs finished in the last 3 days")
    verifyHidden("sacct")
    compare(w.tooltip(), "cluster: 1 running, 0 pending")
  }

  function test_sacct_failed() {
    answer(failed())
    verify(w.reachable && w.historyFailed)
    verifyShown("train")
    verifyShown("sacct failed")
    verifyShown("ssh cluster sacct -X")
    verifyHidden("No jobs finished")
    verifyHidden("Cannot reach")
    verify(w.tooltip().indexOf("1 running") >= 0 && w.tooltip().indexOf("sacct failed") >= 0)
  }

  function test_unreachable() {
    verifyShown("Connecting to cluster")
    answer("")
    verify(!w.reachable)
    verifyShown("Cannot reach cluster over ssh")
    verifyShown("squeue --me")
    verifyHidden("sacct")
    verifyHidden("No jobs")
  }

  function test_waiting_for_network_is_not_a_failure() {
    answer("")
    w.netUp = false
    verifyHidden("Cannot reach")
    w.netUp = true
    verifyShown("Connecting to cluster")
  }

  function test_history_kept_with_its_own_time() {
    answer(ok(job("1", "COMPLETED", day(0.1))))
    verifyHidden("No jobs finished")
    var queried = w.historyMs
    w.historyMs = queried - 2 * 86400000
    answer(failed(job("2", "FAILED", day(0))))
    compare(w.recent.length, 1)
    compare(w.recent[0].id, "1")
    verify(w.updatedMs >= queried)
    compare(w.historyMs, queried - 2 * 86400000)
    verifyShown("job1")
    verifyShown("updated " + new Date(w.historyMs).toLocaleString(Qt.locale("en_US"), "d MMM HH:mm"))

    answer("")
    verifyShown("job1")
    verifyHidden("train")
    verifyShown("updated " + new Date(w.historyMs).toLocaleString(Qt.locale("en_US"), "d MMM HH:mm"))
  }

  function test_recovery_reports_only_new_jobs() {
    var old = job("1", "COMPLETED", day(1))
    answer(ok(old))
    compare(sent.length, 0)
    answer(failed())
    answer("")
    compare(sent.length, 0)
    answer(ok(job("2", "FAILED", day(0)) + old))
    compare(sent, ["job2 (FAILED), 00:10:00"])
    verify(!w.historyFailed)
    answer(ok(job("2", "FAILED", day(0)) + old))
    compare(sent.length, 1)
  }

  function test_recovery_through_partial_history() {
    var old = job("1", "COMPLETED", day(1))
    answer(ok(old))
    answer(failed())
    answer(ok(""))
    answer(ok(old))
    compare(sent, [])
  }

  function test_requeued_job_reported_again() {
    answer(ok(job("1", "NODE_FAIL", day(1))))
    answer(ok(job("1", "COMPLETED", day(0))))
    compare(sent, ["job1, 00:10:00"])
  }

  function test_first_job_after_empty_history() {
    answer(ok(""))
    answer(ok(job("1", "COMPLETED", day(0))))
    compare(sent, ["job1, 00:10:00"])
  }

  function test_reported_file_from_older_version() {
    var end = day(0)
    w.reported = { "1": true }
    answer(ok(job("1", "COMPLETED", end)))
    compare(sent, [])
    compare(w.reported["1"], end)
  }

  function test_reported_jobs_forgotten_after_a_week() {
    w.reported = { "1": day(8), "2": day(6) }
    answer(ok(""))
    verify(w.reported["1"] === undefined)
    verify(w.reported["2"] !== undefined)
  }

  function test_cut_answer() {
    answer(queueLine + "@@SACCT\n" + job("1", "COMPLETED", day(0)))
    verify(w.reachable && w.historyFailed)
    answer(queueLine)
    verify(!w.reachable)
  }

  function test_job_named_like_a_marker() {
    answer("7|@@SACCT|RUNNING|1:00|2:00:00|node1|gpu\n@@SACCT\n" + job("8", "COMPLETED", day(0)).replace("job8", "@@OK") + "@@END\n")
    compare(w.jobs.length, 1)
    verify(w.historyFailed)
  }

  function test_answer_from_previous_host_ignored() {
    w.queriedHost = "cluster"
    w.settings = { host: "other" }
    w.finishQuery(ok(job("1", "COMPLETED", day(0))))
    verify(!w.reachable)
    compare(w.recent.length, 0)
    compare(w.reported, null)
  }
}
