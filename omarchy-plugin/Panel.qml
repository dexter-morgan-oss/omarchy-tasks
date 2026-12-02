import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// Omarchy bar icon for Tasks. Clicking the icon opens a compact three-column
// board with the same store and actions as the GTK app: add, drag between
// columns, reorder, edit title/due/priority, search, clear completed, and open
// the full board when you need more room.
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
  property string editError: ""
  property string actionError: ""
  property string filterText: ""
  property bool searchOpen: false
  property string addStatus: "todo"
  property int selectedTaskId: -1
  property int editingTaskId: -1
  property string editTitle: ""
  property string editDue: ""
  property string editPriority: "med"
  property string editStatus: "todo"
  property bool editConfirmDelete: false
  property bool clearConfirm: false
  property var draggingTask: null
  property string dropStatus: ""
  property var actionCallback: null

  readonly property var columns: [
    { key: "todo", label: "TO DO" },
    { key: "progress", label: "IN PROGRESS" },
    { key: "done", label: "DONE" }
  ]
  readonly property var counts: countByStatus(tasks)
  readonly property var selectedTask: taskById(selectedTaskId)
  readonly property var editingTask: taskById(editingTaskId)
  readonly property bool editorOpen: editingTaskId >= 0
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

  function countByStatus(list) {
    var counts = { todo: 0, progress: 0, done: 0 }
    for (var i = 0; i < list.length; i++) {
      var status = list[i].status
      if (counts[status] !== undefined) counts[status] += 1
    }
    return counts
  }

  function taskById(id) {
    if (id < 0) return null
    for (var i = 0; i < tasks.length; i++)
      if (tasks[i].id === id) return tasks[i]
    return null
  }

  function columnLabel(status) {
    for (var i = 0; i < columns.length; i++)
      if (columns[i].key === status) return columns[i].label
    return status
  }

  function matchesFilter(task) {
    if (filterText === "") return true
    return task.title.toLowerCase().indexOf(filterText.toLowerCase()) >= 0
  }

  // Preserve store order: dragging a card above another one is persisted by
  // the CLI, and the GTK board reads the same order.
  function tasksFor(status) {
    var out = []
    for (var i = 0; i < tasks.length; i++)
      if (tasks[i].status === status && matchesFilter(tasks[i])) out.push(tasks[i])
    return out
  }

  function applyStore(text) {
    if (!text || String(text).trim() === "") {
      tasks = []
      storeError = ""
      if (!taskById(selectedTaskId)) selectedTaskId = -1
      if (!taskById(editingTaskId)) closeEditor()
      return
    }
    try {
      var parsed = JSON.parse(text)
      var list = parsed && Array.isArray(parsed.tasks) ? parsed.tasks : []
      var normalized = []
      for (var i = 0; i < list.length; i++) normalized.push(normalize(list[i]))
      tasks = normalized
      storeError = ""
      if (!taskById(selectedTaskId)) selectedTaskId = -1
      if (!taskById(editingTaskId)) closeEditor()
      if (opened && selectedTaskId < 0) {
        var first = firstVisibleTask()
        if (first) selectedTaskId = first.id
      }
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
        root.editError = ""
        root.actionError = ""
        var callback = root.actionCallback
        root.actionCallback = null
        if (callback) callback()
        root.reloadStore()
      } else {
        root.actionError = String(actionStderr.text || "").trim()
          || "Could not update task"
      }
    }
  }

  function parseDueToken(token) {
    var value = String(token || "").trim().toLowerCase()
    if (value === "" || value === "off" || value === "none" || value === "-")
      return ""
    if (value === "today") return todayIso()
    if (value === "tomorrow") {
      var tomorrow = new Date()
      tomorrow.setDate(tomorrow.getDate() + 1)
      return isoDate(tomorrow)
    }
    if (/^\d{4}-\d{2}-\d{2}$/.test(value)) {
      var date = new Date(value + "T00:00:00")
      if (!isNaN(date.getTime()) && isoDate(date) === value) return value
    }
    return null
  }

  // Same quick syntax as the GTK board: "!high", ".low", and a trailing date.
  function parseQuick(raw) {
    var value = String(raw || "").trim()
    var priority = "med"
    if (value.charAt(0) === "!") {
      priority = "high"
      value = value.slice(1).trim()
    } else if (value.charAt(0) === ".") {
      priority = "low"
      value = value.slice(1).trim()
    }
    var due = ""
    var split = value.lastIndexOf(" ")
    if (split >= 0) {
      var token = value.slice(split + 1)
      var parsed = parseDueToken(token)
      if (parsed !== null) {
        due = parsed
        value = value.slice(0, split).trim()
      }
    }
    return { title: value, priority: priority, due: due }
  }

  function addTask(text) {
    if (addProcess.running) return
    var parsed = parseQuick(text)
    if (parsed.title === "") return
    root.addError = ""
    // `bash -lc` picks up the login PATH. Positional arguments keep titles
    // with quotes or leading dashes intact.
    addProcess.command = ["bash", "-lc",
      'tasks add -p "$1" --due "$2" --status "$3" -- "$4"',
      "tasks-add", parsed.priority, parsed.due, root.addStatus, parsed.title]
    addProcess.running = true
  }

  function runAction(command, callback) {
    if (actionProcess.running) return false
    root.actionError = ""
    root.editError = ""
    root.actionCallback = callback || null
    actionProcess.command = command
    actionProcess.running = true
    return true
  }

  function updateTask(task, flags, callback) {
    if (!task) return false
    var command = ["bash", "-lc", 'tasks update "$@"', "tasks-update",
                   String(task.id)]
    for (var i = 0; i < flags.length; i++) command.push(flags[i])
    return runAction(command, callback)
  }

  function setStatus(task, status, beforeId) {
    if (!task) return
    if (task.status === status && (!beforeId || beforeId === task.id)) {
      keyCatcher.forceActiveFocus()
      return
    }
    var flags = ["--status=" + status]
    if (beforeId && beforeId !== task.id) flags.push("--before=" + beforeId)
    if (!updateTask(task, flags, function() {
      root.selectedTaskId = task.id
      keyCatcher.forceActiveFocus()
    })) root.actionError = "Another change is still saving"
  }

  function cyclePriority(task) {
    if (!task) return
    var order = ["high", "med", "low"]
    var index = order.indexOf(task.priority)
    if (!updateTask(task, ["--priority=" + order[(index + 1) % order.length]]))
      root.actionError = "Another change is still saving"
  }

  function deleteTask(task, callback) {
    if (!task) return
    runAction(["bash", "-lc", 'tasks rm "$1"', "tasks-rm", String(task.id)],
      function() {
        if (root.selectedTaskId === task.id) root.selectedTaskId = -1
        if (root.editingTaskId === task.id) root.closeEditor()
        if (callback) callback()
      })
  }

  function clearDone() {
    if (root.counts.done === 0) return
    runAction(["bash", "-lc", 'tasks clear-done', "tasks-clear"], function() {
      root.selectedTaskId = -1
      root.closeEditor()
    })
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
    return task.status !== "done" && task.due !== "" && task.due < todayIso()
  }

  function metaText(task) {
    var due = dueLabel(task.due)
    if (due === "") {
      if (task.status === "done") return "Done"
      return task.status === "progress" ? "In progress" : "To do"
    }
    if (task.status === "done") return "Done · " + due
    return (task.status === "progress" ? "In progress · " : "") + due
  }

  function metaColor(task) {
    if (isOverdue(task)) return root.urgent
    if (task.status === "done") return root.dim
    if (task.status === "progress") return root.foreground
    return root.dim
  }

  function titleColor(task) {
    if (task.status === "done") return root.dim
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

  function firstVisibleTask() {
    for (var i = 0; i < columns.length; i++) {
      var list = tasksFor(columns[i].key)
      if (list.length > 0) return list[0]
    }
    return null
  }

  function selectTask(task) {
    if (task) root.selectedTaskId = task.id
  }

  function startEdit(task, field) {
    if (!task) return
    root.selectedTaskId = task.id
    root.editingTaskId = task.id
    root.editTitle = task.title
    root.editDue = task.due
    root.editPriority = task.priority
    root.editStatus = task.status
    root.editConfirmDelete = false
    root.editError = ""
    if (editTitleField) editTitleField.text = task.title
    if (editDueField) editDueField.text = task.due
    Qt.callLater(function() {
      if (field === "due" && editDueField) {
        editDueField.forceActiveFocus()
        editDueField.selectAll()
      } else if (editTitleField) {
        editTitleField.forceActiveFocus()
        editTitleField.selectAll()
      }
    })
  }

  function closeEditor() {
    root.editingTaskId = -1
    root.editConfirmDelete = false
    root.editError = ""
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function saveEditor() {
    var task = root.editingTask
    if (!task) return
    var title = String(root.editTitle || "").trim()
    if (title === "") {
      root.editError = "A title is required"
      return
    }
    var due = parseDueToken(root.editDue)
    if (due === null) {
      root.editError = "Use YYYY-MM-DD, today, tomorrow, or off"
      return
    }
    var ok = updateTask(task, [
      "--title=" + title,
      "--due=" + (due === "" ? "off" : due),
      "--priority=" + root.editPriority,
      "--status=" + root.editStatus
    ], function() { root.closeEditor() })
    if (!ok) root.editError = "Another change is still saving"
  }

  function moveSelection(dx, dy) {
    var current = root.selectedTask
    if (!current) {
      selectTask(firstVisibleTask())
      return
    }
    var order = ["todo", "progress", "done"]
    var column = order.indexOf(current.status)
    if (column < 0) column = 0
    if (dx !== 0) {
      var step = dx > 0 ? 1 : -1
      column += step
      while (column >= 0 && column < order.length) {
        var target = tasksFor(order[column])
        if (target.length > 0) {
          selectTask(target[0])
          return
        }
        column += step
      }
      return
    }
    var list = tasksFor(current.status)
    if (list.length === 0) return
    var index = 0
    for (var i = 0; i < list.length; i++)
      if (list[i].id === current.id) index = i
    index = Math.max(0, Math.min(list.length - 1, index + dy))
    selectTask(list[index])
  }

  function moveSelected(status) {
    if (root.selectedTask) setStatus(root.selectedTask, status)
  }

  function cycleSelectedPriority() {
    if (root.selectedTask) cyclePriority(root.selectedTask)
  }

  function clearSelectedSearch() {
    root.filterText = ""
    if (searchField) searchField.text = ""
    root.searchOpen = false
    keyCatcher.forceActiveFocus()
  }

  // ---------------------------------------------------------------- panel

  onOpenedChanged: {
    if (opened) {
      root.reloadStore()
      root.addError = ""
      root.actionError = ""
      root.clearConfirm = false
      if (!root.selectedTask) selectTask(firstVisibleTask())
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
      focusTimer.restart()
    } else {
      root.closeEditor()
      root.draggingTask = null
      root.dropStatus = ""
      root.searchOpen = false
      root.filterText = ""
      if (searchField) searchField.text = ""
      root.clearConfirm = false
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

    // A single Nerd Font mark, like the Wi-Fi, Bluetooth and audio icons
    // around it. The outlined check reads as "task" and stays crisp at this
    // small bar size.
    iconComponent: Component {
      TaskMark {
        anchors.centerIn: parent
        glyphSize: Style.bar.iconFont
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
    contentWidth: panel.fittedContentWidth(Style.space(560))
    contentHeight: panel.fittedContentHeight(contentColumn.implicitHeight, Style.space(560))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: addField.activeFocus || searchField.activeFocus
               || editTitleField.activeFocus || editDueField.activeFocus

      onCloseRequested: {
        if (root.editorOpen) root.closeEditor()
        else if (root.searchOpen) root.clearSelectedSearch()
        else root.close()
      }
      onActivateRequested: if (!root.editorOpen) root.startEdit(root.selectedTask)
      onDeleteRequested: {
        if (!root.editorOpen && root.selectedTask) root.deleteTask(root.selectedTask)
      }
      onMoveRequested: function(dx, dy) { root.moveSelection(dx, dy) }
      onTextKey: function(text) {
        if (root.editorOpen) return
        var key = text.toLowerCase()
        if (key === "a") {
          addField.forceActiveFocus()
        } else if (key === "/") {
          root.searchOpen = true
          Qt.callLater(function() { searchField.forceActiveFocus() })
        } else if (key === "o") {
          root.openBoard()
        } else if (key === "c") {
          if (root.counts.done > 0) root.clearDone()
        } else if (key === "e") {
          root.startEdit(root.selectedTask)
        } else if (key === "n") {
          root.startEdit(root.selectedTask, "due")
        } else if (key === "p") {
          root.cycleSelectedPriority()
        } else if (key === "1") {
          root.moveSelected("todo")
        } else if (key === "2") {
          root.moveSelected("progress")
        } else if (key === "3") {
          root.moveSelected("done")
        }
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: root.draggingTask === null
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: contentColumn
          width: flick.width
          spacing: Style.space(10)

          PanelHero {
            width: parent.width
            title: "Tasks"
            meta: root.summary
            foreground: root.foreground
            fontFamily: root.fontFamily

            iconComponent: Component {
              TaskMark {
                width: Style.font.display
                height: Style.font.display
                glyphSize: Style.font.display
                markColor: root.foreground
              }
            }
          }

          Row {
            id: addRow
            width: parent.width
            spacing: Style.space(6)

            TextField {
              id: addField
              width: addRow.width - addStatusButton.width - addRow.spacing
              placeholderText: "Add a task to " + root.columnLabel(root.addStatus)
                + " — ! high · . low · date"
              foreground: root.foreground
              accent: Color.accent
              font.family: root.fontFamily
              verticalPadding: Style.space(5)
              onAccepted: root.addTask(text)
              Keys.onEscapePressed: {
                text = ""
                keyCatcher.forceActiveFocus()
              }
            }

            Button {
              id: addStatusButton
              width: Math.max(Style.space(66), implicitWidth)
              height: addField.height
              text: root.columnLabel(root.addStatus)
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: {
                var order = ["todo", "progress", "done"]
                var index = order.indexOf(root.addStatus)
                root.addStatus = order[(index + 1) % order.length]
                addField.forceActiveFocus()
              }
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

          TextField {
            id: searchField
            visible: root.searchOpen
            width: parent.width
            placeholderText: "Filter tasks — Enter to keep, Esc to clear"
            foreground: root.foreground
            accent: Color.accent
            font.family: root.fontFamily
            verticalPadding: Style.space(5)
            onTextChanged: root.filterText = text
            onAccepted: keyCatcher.forceActiveFocus()
            Keys.onEscapePressed: root.clearSelectedSearch()
          }

          BorderSurface {
            id: editor
            visible: root.editorOpen
            width: parent.width
            implicitHeight: editorColumn.implicitHeight + Style.space(20)
            color: Style.normalFillFor(root.foreground, Color.accent)
            borderSpec: Border.flat(Qt.rgba(root.foreground.r, root.foreground.g,
                                            root.foreground.b, 0.18), 1)
            radius: Style.cornerRadius

            Column {
              id: editorColumn
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              spacing: Style.space(6)

              Row {
                width: parent.width
                spacing: Style.space(8)
                PanelSectionHeader {
                  width: parent.width - editClose.width - parent.spacing
                  text: "EDIT TASK"
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }
                PanelActionButton {
                  id: editClose
                  iconText: "×"
                  size: Style.space(20)
                  foreground: root.foreground
                  onClicked: root.closeEditor()
                }
              }

              TextField {
                id: editTitleField
                width: parent.width
                placeholderText: "Task title"
                foreground: root.foreground
                accent: Color.accent
                font.family: root.fontFamily
                verticalPadding: Style.space(5)
                onTextChanged: root.editTitle = text
                onAccepted: root.saveEditor()
                Keys.onEscapePressed: root.closeEditor()
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                TextField {
                  id: editDueField
                  width: (parent.width - parent.spacing) * 0.55
                  placeholderText: "due — today, tomorrow, off"
                  foreground: root.foreground
                  accent: Color.accent
                  font.family: root.fontFamily
                  verticalPadding: Style.space(5)
                  onTextChanged: root.editDue = text
                  onAccepted: root.saveEditor()
                  Keys.onEscapePressed: root.closeEditor()
                }

                Text {
                  width: parent.width - editDueField.width - parent.spacing
                  anchors.verticalCenter: parent.verticalCenter
                  text: "Priority"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: ["high", "med", "low"]
                  delegate: Button {
                    required property string modelData
                    width: (parent.width - parent.spacing * 2) / 3
                    height: Style.space(26)
                    text: modelData === "med" ? "Medium"
                      : modelData.charAt(0).toUpperCase() + modelData.slice(1)
                    selected: root.editPriority === modelData
                    bordered: true
                    foreground: modelData === "high" ? root.urgent
                      : (modelData === "low" ? root.lowColor : root.foreground)
                    fontFamily: root.fontFamily
                    onClicked: root.editPriority = modelData
                  }
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: root.columns
                  delegate: Button {
                    required property var modelData
                    width: (parent.width - parent.spacing * 2) / 3
                    height: Style.space(26)
                    text: modelData.label
                    selected: root.editStatus === modelData.key
                    bordered: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    onClicked: root.editStatus = modelData.key
                  }
                }
              }

              Text {
                visible: root.editError !== ""
                width: parent.width
                text: root.editError
                color: root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              Row {
                width: parent.width
                spacing: Style.space(6)

                Button {
                  width: (parent.width - parent.spacing * 3) / 4
                  height: Style.space(28)
                  text: "Save"
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.saveEditor()
                }
                Button {
                  width: (parent.width - parent.spacing * 3) / 4
                  height: Style.space(28)
                  text: "Cancel"
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.closeEditor()
                }
                Button {
                  width: (parent.width - parent.spacing * 3) / 2
                  height: Style.space(28)
                  text: root.editConfirmDelete ? "Confirm delete" : "Delete"
                  bordered: true
                  foreground: root.urgent
                  fontFamily: root.fontFamily
                  onClicked: {
                    if (!root.editConfirmDelete) root.editConfirmDelete = true
                    else root.deleteTask(root.editingTask)
                  }
                }
              }
            }
          }

          PanelSeparator { foreground: root.foreground }

          Row {
            id: board
            width: parent.width
            spacing: Style.space(8)
            readonly property real colWidth: (width - spacing * 2) / 3

            Repeater {
              model: root.columns

              delegate: Item {
                id: columnItem
                required property var modelData
                required property int index

                readonly property string status: modelData.key
                readonly property var list: root.tasksFor(status)

                width: board.colWidth
                height: Math.max(columnContent.implicitHeight, Style.space(92))
                z: root.draggingTask && root.draggingTask.status === status ? 5 : 0

                Rectangle {
                  anchors.fill: parent
                  color: root.dropStatus === columnItem.status
                    ? Style.hoverFillFor(root.foreground, Color.accent) : "transparent"
                  radius: Style.cornerRadius
                  border.width: 1
                  border.color: root.dropStatus === columnItem.status
                    ? Color.accent : Qt.rgba(root.foreground.r, root.foreground.g,
                                             root.foreground.b, 0.10)
                }

                DropArea {
                  anchors.fill: parent
                  keys: ["task"]
                  onEntered: root.dropStatus = columnItem.status
                  onExited: if (root.dropStatus === columnItem.status) root.dropStatus = ""
                  onDropped: function(drop) {
                    if (!drop.source || !drop.source.task) return
                    root.dropStatus = ""
                    root.setStatus(drop.source.task, columnItem.status)
                    drop.acceptProposedAction()
                  }
                }

                Column {
                  id: columnContent
                  width: parent.width
                  spacing: Style.space(4)

                  Row {
                    width: parent.width
                    height: Style.space(26)
                    spacing: Style.space(4)

                    Text {
                      width: parent.width - countText.width - addButton.width
                        - parent.spacing * 2
                      anchors.verticalCenter: parent.verticalCenter
                      text: columnItem.modelData.label
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      elide: Text.ElideRight
                    }
                    Text {
                      id: countText
                      anchors.verticalCenter: parent.verticalCenter
                      text: columnItem.list.length
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                    PanelActionButton {
                      id: addButton
                      iconText: "+"
                      size: Style.space(20)
                      foreground: root.foreground
                      tooltipText: "Add to " + columnItem.modelData.label
                      onClicked: {
                        root.addStatus = columnItem.status
                        addField.forceActiveFocus()
                      }
                    }
                  }

                  Repeater {
                    model: columnItem.list

                    delegate: Item {
                      id: card
                      required property var modelData
                      required property int index

                      readonly property var task: modelData
                      readonly property bool selected: root.selectedTaskId === task.id

                      width: columnContent.width
                      height: Math.max(Style.space(38), cardRow.implicitHeight + Style.space(12))
                      z: Drag.active ? 30 : 0

                      Drag.active: cardMouse.drag.active
                      Drag.source: card
                      Drag.hotSpot.x: cardMouse.mouseX
                      Drag.hotSpot.y: cardMouse.mouseY
                      Drag.keys: ["task"]
                      Drag.supportedActions: Qt.MoveAction
                      Drag.proposedAction: Qt.MoveAction

                      Drag.onActiveChanged: {
                        if (Drag.active) {
                          root.draggingTask = task
                          root.selectedTaskId = task.id
                        } else {
                          root.draggingTask = null
                          root.dropStatus = ""
                        }
                      }

                      CursorSurface {
                        id: cardSurface
                        anchors.fill: parent
                        hasCursor: card.selected
                        foreground: root.foreground
                        bordered: true
                        radius: Style.cornerRadius
                      }

                      Row {
                        id: cardRow
                        z: 1
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Style.space(8)
                        anchors.rightMargin: Style.space(8)
                        spacing: Style.space(7)

                        Rectangle {
                          id: priorityDot
                          anchors.verticalCenter: parent.verticalCenter
                          width: Style.space(8)
                          height: width
                          radius: width / 2
                          color: root.titleColor(card.task)

                          MouseArea {
                            anchors.fill: parent
                            anchors.margins: -Style.space(4)
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.cyclePriority(card.task)
                          }
                        }

                        Column {
                          width: parent.width - priorityDot.width - parent.spacing
                          anchors.verticalCenter: parent.verticalCenter
                          spacing: Style.space(1)

                          Text {
                            width: parent.width
                            text: card.task.title
                            color: root.titleColor(card.task)
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.body
                            font.strikeout: card.task.status === "done"
                            elide: Text.ElideRight
                          }

                          Text {
                            width: parent.width
                            text: root.metaText(card.task)
                            color: root.metaColor(card.task)
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                            elide: Text.ElideRight
                          }
                        }
                      }

                      MouseArea {
                        id: cardMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        preventStealing: true
                        drag.target: card
                        drag.axis: Drag.XAndYAxis
                        drag.threshold: 8

                        onClicked: function(mouse) {
                          root.selectedTaskId = card.task.id
                          if (mouse.button === Qt.RightButton) root.startEdit(card.task)
                        }
                        onDoubleClicked: root.startEdit(card.task)
                      }

                      DropArea {
                        anchors.fill: parent
                        keys: ["task"]
                        enabled: !card.Drag.active
                        onDropped: function(drop) {
                          if (!drop.source || !drop.source.task) return
                          root.dropStatus = ""
                          root.setStatus(drop.source.task, columnItem.status, card.task.id)
                          drop.acceptProposedAction()
                        }
                      }

                      PanelToolTip {
                        visible: cardMouse.containsMouse && !card.Drag.active
                        text: "Drag to move · double-click to edit · click dot for priority"
                        fontFamily: root.fontFamily
                      }
                    }
                  }

                  Text {
                    visible: columnItem.list.length === 0
                    width: parent.width
                    height: Style.space(52)
                    text: root.filterText !== "" ? "No matches" : "Drop a task here"
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                  }
                }
              }
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(8)

            Button {
              width: (parent.width - parent.spacing * 2) / 3
              height: Style.space(30)
              text: "Open board"
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.openBoard()
            }
            Button {
              width: (parent.width - parent.spacing * 2) / 3
              height: Style.space(30)
              text: root.clearConfirm ? "Confirm clear" : "Clear done"
              bordered: true
              enabled: root.counts.done > 0
              foreground: root.counts.done > 0 ? root.urgent : root.dim
              fontFamily: root.fontFamily
              onClicked: {
                if (!root.clearConfirm) root.clearConfirm = true
                else {
                  root.clearConfirm = false
                  root.clearDone()
                }
              }
            }
            Button {
              width: (parent.width - parent.spacing * 2) / 3
              height: Style.space(30)
              text: "Search"
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: {
                root.searchOpen = true
                Qt.callLater(function() { searchField.forceActiveFocus() })
              }
            }
          }

          Text {
            width: parent.width
            text: root.actionError !== ""
              ? root.actionError
              : (root.storeError !== "" ? root.storeError
              : "drag to move · double-click edit · 1/2/3 column · c clear · o board · esc close")
            color: root.actionError !== "" || root.storeError !== "" ? root.urgent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
          }
        }
      }
    }
  }

  // Shared logo: an outlined check mark from the Nerd Font set Omarchy uses
  // for its own bar icons. The bar renders it small; the panel hero renders
  // the same glyph at display size.
  component TaskMark: Item {
    id: mark
    property color markColor: root.foreground
    // The bar's Loader stretches its item to the 16 px optical canvas, so the
    // glyph size must be independent of the item's width and height.
    property int glyphSize: Style.font.display
    implicitWidth: glyphSize
    implicitHeight: glyphSize

    Text {
      anchors.centerIn: parent
      text: "󰄴"
      color: mark.markColor
      font.family: root.fontFamily
      font.pixelSize: mark.glyphSize
    }
  }

}
