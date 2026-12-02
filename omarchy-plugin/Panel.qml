import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// Omarchy bar icon for Tasks. Clicking the icon opens a compact panel — the
// same feel as the Wi-Fi and Bluetooth popups — instead of launching the full
// GTK board. The panel lists active tasks, lets you add one, mark one done,
// and open the full board when you need the kanban view.
Panel {
  id: root
  moduleName: "dexter.tasks"
  ipcTarget: "dexter.tasks"
  manageIpc: false

  // The bar sizes a module slot from these; without them the slot collapses
  // to 0x0 and the icon never appears.
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color lowColor: Qt.darker(foreground, 1.25)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Same store the GTK app and the `tasks` CLI use.
  readonly property string dataHome: {
    var env = Quickshell.env("XDG_DATA_HOME")
    if (env && env !== "") return env
    var home = Quickshell.env("HOME")
    return (home && home !== "") ? home + "/.local/share" : ""
  }
  readonly property string storePath: dataHome === "" ? "" : dataHome + "/tasks/tasks.json"

  property var tasks: []
  property string storeError: ""
  property string addError: ""
  property int cursor: -1

  readonly property var counts: countByStatus(tasks)
  readonly property var rows: activeList(tasks).slice(0, 8)
  readonly property string summary: summaryText()

  // ---------------------------------------------------------------- store

  function normalize(task) {
    var status = task && task.status
    if (status !== "todo" && status !== "progress" && status !== "done")
      status = task && task.done ? "done" : "todo"
    return {
      id: Number(task && task.id) || 0,
      title: String(task && task.title || "(untitled)"),
      status: status,
      done: status === "done",
      priority: (task && (task.priority === "high" || task.priority === "low"))
        ? task.priority : "med",
      due: task && task.due ? String(task.due) : "",
      created: task && task.created ? String(task.created) : ""
    }
  }

  function priorityRank(priority) {
    return priority === "high" ? 0 : (priority === "low" ? 2 : 1)
  }

  function sortTasks(list) {
    var out = list.slice()
    out.sort(function(x, y) {
      if (x.done !== y.done) return x.done ? 1 : -1
      var dx = x.due === "" ? "9999-99-99" : x.due
      var dy = y.due === "" ? "9999-99-99" : y.due
      if (dx !== dy) return dx < dy ? -1 : 1
      var px = priorityRank(x.priority)
      var py = priorityRank(y.priority)
      if (px !== py) return px - py
      return x.id - y.id
    })
    return out
  }

  function countByStatus(list) {
    var counts = { todo: 0, progress: 0, done: 0 }
    for (var i = 0; i < list.length; i++) {
      var status = list[i].status
      if (counts[status] !== undefined) counts[status] += 1
    }
    return counts
  }

  function activeList(list) {
    var out = []
    for (var i = 0; i < list.length; i++)
      if (list[i].status !== "done") out.push(list[i])
    return sortTasks(out)
  }

  function applyStore(text) {
    if (!text || String(text).trim() === "") {
      tasks = []
      storeError = ""
      cursor = -1
      return
    }
    try {
      var parsed = JSON.parse(text)
      var list = parsed && Array.isArray(parsed.tasks) ? parsed.tasks : []
      var normalized = []
      for (var i = 0; i < list.length; i++) normalized.push(normalize(list[i]))
      tasks = normalized
      storeError = ""
      cursor = activeList(normalized).length > 0 ? 0 : -1
    } catch (e) {
      storeError = "Could not read tasks.json"
    }
  }

  function reloadStore() {
    if (root.storePath !== "") storeFile.reload()
  }

  FileView {
    id: storeFile
    path: root.storePath
    watchChanges: true
    printErrors: false
    onLoaded: root.applyStore(text())
    onFileChanged: reload()
    onLoadFailed: root.applyStore("")
  }

  // Atomic writes replace the inode, which can break a file watch. Re-reading
  // while the panel is open keeps it honest after a CLI or GUI save.
  Timer {
    interval: 2000
    running: root.opened
    repeat: true
    onTriggered: root.reloadStore()
  }

  // ---------------------------------------------------------------- actions

  Process {
    id: addProcess
    command: []
    stderr: StdioCollector { id: addStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.addError = ""
        addField.text = ""
        root.reloadStore()
      } else {
        root.addError = String(addStderr.text || "").trim() || "Could not add task"
      }
    }
  }

  Process {
    id: actionProcess
    command: []
    stderr: StdioCollector { id: actionStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.addError = ""
        root.reloadStore()
      } else {
        root.addError = String(actionStderr.text || "").trim() || "Could not update task"
      }
    }
  }

  function addTask(text) {
    var value = String(text || "").trim()
    if (value === "" || addProcess.running) return
    root.addError = ""
    // `bash -lc` picks up the login PATH, and `--` protects titles that
    // begin with a dash.
    addProcess.command = ["bash", "-lc", 'tasks add -- "$1"', "tasks-add", value]
    addProcess.running = true
  }

  function toggleDone(task) {
    if (!task || actionProcess.running) return
    root.addError = ""
    actionProcess.command = ["bash", "-lc", 'tasks "$1" "$2"',
                             "tasks-action", "done", String(task.id)]
    actionProcess.running = true
    keyCatcher.forceActiveFocus()
  }

  function openBoard() {
    if (root.bar)
      root.bar.run("omarchy-launch-or-focus org.omarchy.tasks 'uwsm-app -- tasks-gui'")
    root.close()
  }

  // ---------------------------------------------------------------- dates

  function pad2(value) { return value < 10 ? "0" + value : "" + value }

  function isoDate(date) {
    return date.getFullYear() + "-" + pad2(date.getMonth() + 1)
      + "-" + pad2(date.getDate())
  }

  function todayIso() { return isoDate(new Date()) }

  function dayDiff(due) {
    var today = new Date(todayIso() + "T00:00:00")
    var target = new Date(due + "T00:00:00")
    if (isNaN(target.getTime())) return 0
    return Math.round((target.getTime() - today.getTime()) / 86400000)
  }

  function dueLabel(due) {
    if (!due) return ""
    var diff = dayDiff(due)
    if (diff === 0) return "Today"
    if (diff === 1) return "Tomorrow"
    if (diff === -1) return "Yesterday"
    if (diff < 0) return Math.abs(diff) + "d overdue"
    if (diff < 7) return "in " + diff + "d"
    return due.slice(5)
  }

  function isOverdue(task) {
    return task.due !== "" && task.due < todayIso()
  }

  function metaText(task) {
    var due = dueLabel(task.due)
    if (due === "") return task.status === "progress" ? "In progress" : "To do"
    return (task.status === "progress" ? "In progress · " : "") + due
  }

  function metaColor(task) {
    if (isOverdue(task)) return root.urgent
    if (task.status === "progress") return root.foreground
    return root.dim
  }

  function titleColor(task) {
    if (task.priority === "high") return root.urgent
    if (task.priority === "low") return root.lowColor
    return root.foreground
  }

  function summaryText() {
    var open = counts.todo + counts.progress
    if (open === 0)
      return counts.done > 0 ? "All clear · " + counts.done + " done" : "No tasks yet"
    var parts = [open + " open"]
    if (counts.progress > 0) parts.push(counts.progress + " in progress")
    return parts.join(" · ")
  }

  function moveCursor(delta) {
    var n = rows.length
    if (n === 0) return
    cursor = ((cursor < 0 ? 0 : cursor) + delta + n) % n
  }

  function activateCursor() {
    if (cursor >= 0 && cursor < rows.length) toggleDone(rows[cursor])
  }

  // ---------------------------------------------------------------- panel

  onOpenedChanged: {
    if (opened) {
      root.reloadStore()
      root.addError = ""
      if (root.rows.length > 0 && root.cursor < 0) root.cursor = 0
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
      focusTimer.restart()
    }
  }

  Timer {
    id: focusTimer
    interval: 120
    onTriggered: if (root.opened) keyCatcher.forceActiveFocus()
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    tooltipText: "Tasks — open the compact board"
    onPressed: function(code) {
      if (code === Qt.LeftButton) root.toggle()
      else if (code === Qt.RightButton) root.openBoard()
    }

    // Kanban mark: three columns of decreasing fill, like the app's logo.
    iconComponent: Component {
      KanbanMark {
        anchors.centerIn: parent
        width: Math.max(8, Math.min(parent.width, parent.height) - 10)
        height: width
        markColor: button.active && button.useActiveColor
          ? button.activeColor : button.foreground
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(360))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(520))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: addField.activeFocus
      onMoveRequested: function(dx, dy) { if (dy !== 0) root.moveCursor(dy) }
      onActivateRequested: root.activateCursor()
      onCloseRequested: root.close()
      onTextKey: function(text) {
        if (text === "a" || text === "A") addField.forceActiveFocus()
        else if (text === "o" || text === "O") root.openBoard()
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: flick.width
          spacing: Style.space(12)

          PanelHero {
            width: parent.width
            title: "Tasks"
            meta: root.summary
            foreground: root.foreground
            fontFamily: root.fontFamily

            iconComponent: Component {
              KanbanMark {
                width: Style.font.display
                height: Style.font.display
                markColor: root.foreground
              }
            }
          }

          Row {
            id: stats
            width: parent.width
            spacing: Style.space(8)

            Stat {
              width: (stats.width - stats.spacing * 2) / 3
              label: "TO DO"
              value: root.counts.todo
            }
            Stat {
              width: (stats.width - stats.spacing * 2) / 3
              label: "DOING"
              value: root.counts.progress
            }
            Stat {
              width: (stats.width - stats.spacing * 2) / 3
              label: "DONE"
              value: root.counts.done
            }
          }

          TextField {
            id: addField
            width: parent.width
            placeholderText: "Add a task and press Enter"
            foreground: root.foreground
            accent: Color.accent
            font.family: root.fontFamily
            onAccepted: root.addTask(text)
            Keys.onEscapePressed: {
              text = ""
              keyCatcher.forceActiveFocus()
            }
          }

          Text {
            visible: root.addError !== ""
            width: parent.width
            text: root.addError
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          PanelSeparator { foreground: root.foreground }

          PanelSectionHeader {
            width: parent.width
            text: "UP NEXT"
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Column {
            id: taskList
            width: parent.width
            spacing: Style.space(2)

            Repeater {
              model: root.rows

              delegate: CursorSurface {
                id: row
                required property var modelData
                required property int index

                readonly property var task: modelData
                readonly property bool rowSelected: root.cursor === index

                width: taskList.width
                implicitHeight: rowContent.implicitHeight + Style.space(10)
                hasCursor: rowSelected
                current: row.task.status === "progress"
                foreground: root.foreground

                MouseArea {
                  id: rowMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  acceptedButtons: Qt.LeftButton | Qt.RightButton
                  cursorShape: Qt.PointingHandCursor
                  onContainsMouseChanged: if (containsMouse) root.cursor = row.index
                  onClicked: function(mouse) {
                    if (mouse.button === Qt.RightButton) root.openBoard()
                    else root.toggleDone(row.task)
                  }
                }

                PanelToolTip {
                  visible: rowMouse.containsMouse
                  text: "Mark done · right-click opens the board"
                  fontFamily: root.fontFamily
                }

                Item {
                  id: rowContent
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(10)
                  anchors.rightMargin: Style.space(10)
                  implicitHeight: Math.max(dot.height, labels.implicitHeight, check.implicitHeight)

                  Rectangle {
                    id: dot
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: Style.space(7)
                    height: width
                    radius: width / 2
                    color: root.titleColor(row.task)
                  }

                  Column {
                    id: labels
                    anchors.left: dot.right
                    anchors.leftMargin: Style.space(10)
                    anchors.right: check.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(1)

                    Text {
                      width: parent.width
                      text: row.task.title
                      color: root.titleColor(row.task)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      elide: Text.ElideRight
                    }

                    Text {
                      width: parent.width
                      text: root.metaText(row.task)
                      color: root.metaColor(row.task)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }

                  Text {
                    id: check
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.task.status === "progress" ? "󰄬" : "󰄱"
                    color: row.rowSelected ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.icon
                  }
                }
              }
            }
          }

          Text {
            visible: root.rows.length === 0
            width: parent.width
            topPadding: Style.space(8)
            bottomPadding: Style.space(8)
            text: root.counts.done > 0
              ? "Nothing on your plate. " + root.counts.done + " completed."
              : "Nothing on your plate."
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            horizontalAlignment: Text.AlignHCenter
          }

          Button {
            width: parent.width
            text: "Open board"
            bordered: true
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.openBoard()
          }

          Text {
            width: parent.width
            text: root.storeError !== "" ? root.storeError : "a add · o open · esc close"
            color: root.storeError !== "" ? root.urgent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignHCenter
          }
        }
      }
    }
  }

  // Three equal bars, decreasing in height. Kept as a nested component so the
  // bar icon and the panel hero use exactly the same mark.
  component KanbanMark: Item {
    id: mark
    property color markColor: root.foreground
    implicitWidth: Style.font.display
    implicitHeight: Style.font.display
    readonly property real columnWidth: Math.max(2, width * 0.22)
    readonly property real gap: Math.max(1, width * 0.08)

    Rectangle {
      x: 0
      y: 0
      width: mark.columnWidth
      height: mark.height
      color: mark.markColor
    }
    Rectangle {
      x: mark.columnWidth + mark.gap
      y: 0
      width: mark.columnWidth
      height: Math.round(mark.height * 0.72)
      color: mark.markColor
      opacity: 0.72
    }
    Rectangle {
      x: (mark.columnWidth + mark.gap) * 2
      y: 0
      width: mark.columnWidth
      height: Math.round(mark.height * 0.44)
      color: mark.markColor
      opacity: 0.46
    }
  }

  component Stat: BorderSurface {
    id: stat
    property string label: ""
    property int value: 0
    implicitHeight: statColumn.implicitHeight + Style.space(14)
    color: Style.normalFillFor(root.foreground, Color.accent)
    borderSpec: Border.flat(Qt.rgba(root.foreground.r, root.foreground.g,
                                    root.foreground.b, 0.12), 1)
    radius: Style.cornerRadius

    Column {
      id: statColumn
      anchors.centerIn: parent
      spacing: Style.space(1)

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: stat.value
        color: stat.value > 0 ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.heading
        font.bold: true
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: stat.label
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }
  }
}
