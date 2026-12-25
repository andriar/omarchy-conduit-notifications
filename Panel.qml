import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The notifications of the last 24 hours, read from the files Omarchy's notification service keeps.
// Those files are only ever read. What was cleared or read is kept in a file of our own, as keys and
// times without any text. A command stored in a notification is never run.
//
//   bar icon : left click opens the list, right click turns Do not disturb on or off
//   row      : click goes to the app that sent it; a stack or a system alert opens instead (Enter)
//   keys     : Up, Down, Left / Right (fold, or show less / all), x or Delete (clear), / (search), u (undo)
Panel {
  id: root
  moduleName: "io.github.andriar.conduit-notifications"
  ipcTarget: "io.github.andriar.conduit-notifications"

  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")
  // Omarchy keeps its own state under ~/.local/state whatever XDG_STATE_HOME says.
  readonly property string sourceDir: Quickshell.env("HOME") + "/.local/state/omarchy/notifications"

  property real now: Date.now() / 1000
  property string failure: ""
  property bool ready: false
  property var rows: []
  property var memo: Model.memory("", now)
  property var items: []
  property var unfolded: ({})
  property var full: ({})
  // Cleared since the popup opened: what Undo brings back.
  property var cleared: []
  property bool searching: false
  property string query: ""
  property string cursor: ""
  property string missing: ""
  property bool dndFailed: false

  readonly property var kept: Model.kept(rows, memo)
  readonly property int unread: Model.unread(kept, memo)
  readonly property bool dnd: Model.quiet(quietFile.text)

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: "Adwaita Sans"

  readonly property string i18nDir: String(Qt.resolvedUrl("i18n")).replace(/^qs:\/\//, "")
  Commons.Translations { id: strings; directory: root.i18nDir }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // ---- files

  Commons.WatchedFile { id: historyFile; path: root.sourceDir + "/history.json"; onTextChanged: root.collectSoon() }
  Commons.WatchedFile { id: liveFile; path: root.sourceDir + "/live.json"; onTextChanged: root.collectSoon() }
  Commons.WatchedFile { id: quietFile; path: root.sourceDir + "/quiet.json" }
  // Shared by every monitor's copy of this widget: each one follows the file.
  Commons.WatchedFile { id: memoFile; path: root.stateHome + "/omarchy-conduit/notifications.json"; onTextChanged: root.loadMemo() }
  FileView { id: memoWriter; path: memoFile.path; atomicWrites: true; printErrors: false; preload: false }

  // A missing file is an empty list; any other failure is said out loud.
  property int openError: 0
  Connections {
    target: historyFile.reader
    function onLoaded() { root.openError = 0; root.collectSoon() }
    function onLoadFailed(error) { root.openError = error === FileViewError.FileNotFound ? 0 : error; root.collectSoon() }
  }

  // Closing a card rewrites both files, so gather once after both have been read.
  Timer { id: gather; interval: 60; onTriggered: root.collect() }
  function collectSoon() { if (!gather.running) gather.start() }
  function collect() {
    now = Date.now() / 1000
    var history = Model.parse(historyFile.text), live = Model.parse(liveFile.text)
    failure = openError !== 0 ? strings.t("error.open") : !history.ok ? strings.t("error.format") : ""
    rows = Model.collect(live.rows, history.rows, now)
    ready = true
    relayout()
  }
  function retry() { historyFile.reread(); liveFile.reread(); collectSoon() }

  function loadMemo() {
    var read = Model.memory(memoFile.text, Date.now() / 1000)
    // No file yet: what is already there counts as read. Keep that moment, or it would move on every read.
    if (!read.known && memo.known) return
    memo = read
    relayout()
  }
  function remember(next) {
    memo = next
    memoWriter.setText(Model.serialise(next))
    relayout()
  }
  Process {
    id: prepare
    command: ["mkdir", "-p", "--", root.stateHome + "/omarchy-conduit"]
    onExited: {
      root.loadMemo()
      if (!root.memo.known) root.remember(Model.markRead(root.memo, []))
    }
  }
  Component.onCompleted: { prepare.running = true; collectSoon() }

  function relayout() {
    items = Model.layout(kept, memo, searching ? query : "", unfolded, now)
    if (cursor !== "" && Model.indexOf(items, cursor) < 0) cursor = ""
  }

  // ---- actions

  onOpenedChanged: {
    missing = ""; dndFailed = false; cursor = ""; query = ""; searching = false; cleared = []
    if (opened) { unfolded = ({}); full = ({}); collect() }
    // Everything listed counts as read once the popup closes; until then the marks stay.
    else if (ready && failure === "") remember(Model.markRead(memo, rows))
  }

  function clear(list) {
    if (!list.length) return
    cleared = cleared.concat(list.map(function(r) { return r.id }))
    remember(Model.hide(memo, list))
  }
  function clearItem(item) {
    if (!item || item.type === "section") return
    if (cursor !== "") cursor = Model.afterClear(items, item.id)
    clear(item.type === "group" ? item.rows : [item])
  }
  function undo() {
    if (!cleared.length) return
    var ids = cleared
    cleared = []
    remember(Model.unhide(memo, ids))
  }
  function fold(item, open) {
    if (!item || item.type === "section") return
    var map = Object.assign({}, item.type === "group" ? unfolded : full)
    map[item.id] = open
    if (item.type === "group") { unfolded = map; relayout() } else full = map
  }
  function activate(item) {
    if (!item || item.type === "section") return
    if (item.type === "group") fold(item, !item.expanded)
    // Nobody to go to: a system alert opens its own text.
    else if (item.system || item.redacted || item.app === "") fold(item, !full[item.id])
    else if (!windows.running) { windows.target = item; windows.running = true }
  }
  function toggleDnd() {
    if (dndSwitch.running) return
    dndFailed = false
    dndSwitch.command = ["omarchy-shell", "notifications", "setDnd", dnd ? "off" : "on"]
    dndSwitch.running = true
  }
  function startSearch() { searching = true; cursor = "" }
  function stopSearch() { searching = false; query = ""; relayout() }
  onQueryChanged: { cursor = ""; relayout() }

  Process {
    id: windows
    property var target: null
    command: ["timeout", "3", "hyprctl", "clients", "-j"]
    stdout: StdioCollector { id: windowsOut; waitForEnd: true }
    onExited: Qt.callLater(function() {
      var address = Model.findWindow(windowsOut.text, windows.target)
      if (address === "") {
        root.missing = windows.target.id
        missingTimer.restart()
        return
      }
      root.close()
      // The address is checked to be 0x and hex digits only.
      Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:' + address + '" })'])
    })
  }
  Timer { id: missingTimer; interval: 2500; onTriggered: root.missing = "" }

  Process {
    id: dndSwitch
    onExited: function(exitCode) { root.dndFailed = exitCode !== 0; quietFile.reread() }
  }

  // Ages move on while someone looks at them; a closed popup runs no timer.
  Timer { interval: 30000; repeat: true; running: root.opened; onTriggered: root.collect() }

  function ageOf(ts) {
    var age = Model.age(ts, now)
    if (age.at) return Qt.formatTime(new Date(age.at * 1000), "HH:mm")
    return strings.t(age.key).replace("%1", Commons.I18n.formatNumber(age.n))
  }
  function titleOf(row) { return row.redacted ? strings.t("redacted.title") : (row.title || row.label || strings.t("untitled")) }
  function bodyOf(row) { return row.redacted ? strings.t("redacted.body") : row.body }
  function detailOf(item) {
    if (item.type === "group") {
      if (item.expanded) return strings.t("stack.open")
      return [titleOf(item.latest), bodyOf(item.latest).replace(/\n/g, " ")].filter(function(t) { return t }).join(": ")
    }
    if (missing === item.id) return strings.t("notopen").replace("%1", item.label)
    var sender = item.depth > 0 ? "" : item.system ? strings.t("system") : item.label
    return [sender, full[item.id] ? bodyOf(item) : bodyOf(item).replace(/\n/g, " ")].filter(function(t) { return t }).join(" · ")
  }

  // ---- bar

  ConduitBarIcon {
    id: button
    anchors.fill: parent
    bar: root.bar
    icon: root.dnd ? (root.unread > 0 ? "bell-off-unread" : "bell-off") : (root.unread > 0 ? "bell-unread" : "bell")
    opacity: root.unread > 0 ? 1.0 : 0.7
    tooltipText: "Conduit · " + (root.unread > 0
      ? strings.tn("bar.unread", root.unread).arg(Commons.I18n.formatNumber(root.unread)) : strings.t("bar.none"))
      + (root.dnd ? ", " + strings.t("bar.dnd") : "")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.toggleDnd()
      else root.toggle()
    }
  }

  // ---- popup

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    padding: Style.space(24)
    contentWidth: panel.fittedContentWidth(Style.space(432))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(552))

    content: PanelKeyCatcher {
      id: keys
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      blocked: field.activeFocus
      onCloseRequested: root.searching ? root.stopSearch() : root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (blank.kind === "error" && blank.visible) { blank.actionFocused = true; return }
        var item = root.items[Model.indexOf(root.items, root.cursor)]
        if (dy === 0) { root.fold(item, dx > 0); return }
        var next = Model.step(root.items, root.cursor, dy)
        if (root.searching && dy < 0 && next === root.cursor) { root.cursor = ""; field.forceActiveFocus(); return }
        root.cursor = next
        list.reveal()
      }
      onActivateRequested: blank.visible ? blank.activate() : root.activate(root.items[Model.indexOf(root.items, root.cursor)])
      onDeleteRequested: { root.clearItem(root.items[Model.indexOf(root.items, root.cursor)]); Qt.callLater(list.reveal) }
      onTextKey: function(t) {
        if (t === "/" && root.kept.length > 0) root.startSearch()
        else if (t === "u") root.undo()
      }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(18)

        Item {
          id: header
          width: parent.width
          height: Style.space(36)

          Text {
            id: title
            visible: !root.searching
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: strings.t("title")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Math.round(Style.font.title * 1.2)
            font.weight: Font.DemiBold
            Accessible.role: Accessible.Heading
            Accessible.name: root.unread > 0
              ? strings.tn("title.unread", root.unread).arg(Commons.I18n.formatNumber(root.unread)) : text
          }
          ConduitDotNumeral {
            id: count
            visible: !root.searching && !blank.visible && root.unread > 0
            anchors.left: title.right
            anchors.leftMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            slots: String(root.unread).length
            pitch: Style.space(5)
            lit: root.foreground
            text: String(root.unread)
          }
          Text {
            visible: !root.searching && !blank.visible
            anchors.left: count.visible ? count.right : title.right
            anchors.leftMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root.unread > 0 ? strings.t("unread") : strings.t("all.read")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          ConduitField {
            id: field
            visible: root.searching
            anchors.left: parent.left
            anchors.right: closeSearch.left
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            height: parent.height
            placeholderText: strings.t("search")
            Accessible.name: placeholderText
            maximumLength: 200
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            foreground: root.foreground
            onVisibleChanged: if (visible) { text = ""; forceActiveFocus() } else keys.forceActiveFocus()
            onTextChanged: if (root.searching) root.query = text
            Keys.onEscapePressed: root.stopSearch()
            Keys.onDownPressed: toList()
            onAccepted: toList()
            function toList() {
              if (!root.items.length) return
              keys.forceActiveFocus()
              root.cursor = Model.step(root.items, "", 1)
              list.reveal()
            }
          }
          ConduitIconButton {
            id: closeSearch
            visible: root.searching
            anchors.right: parent.right
            anchors.rightMargin: -(width - Style.space(18)) / 2
            anchors.verticalCenter: parent.verticalCenter
            icon: "close"
            tooltipText: strings.t("tip.search.close")
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.stopSearch()
          }

          ConduitIconButton {
            id: clearAll
            visible: !root.searching && !blank.visible
            anchors.right: parent.right
            anchors.rightMargin: -(width - Style.space(18)) / 2
            anchors.verticalCenter: parent.verticalCenter
            icon: "trash"
            tooltipText: strings.t("tip.clear.all")
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: { root.cursor = ""; root.clear(root.kept) }
          }
          ConduitIconButton {
            visible: clearAll.visible
            anchors.right: clearAll.left
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            icon: "search"
            tooltipText: strings.t("tip.search")
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.startSearch()
          }
        }

        ConduitEmptyState {
          id: blank
          onVisibleChanged: actionFocused = false
          visible: !root.ready || root.failure !== "" || root.kept.length === 0
          width: parent.width
          kind: !root.ready ? "loading" : root.failure !== "" ? "error" : "empty"
          icon: kind === "error" ? "question" : "bell"
          title: strings.t(kind)
          hint: kind === "error" ? strings.t("error.hint") + "\n\n" + root.failure : strings.t("empty.hint")
          actionText: kind === "error" ? strings.t("retry") : ""
          ambient: root.opened
          foreground: root.foreground
          fontFamily: root.fontFamily
          onAction: root.retry()
        }
        ConduitEmptyState {
          visible: !blank.visible && root.items.length === 0
          width: parent.width
          icon: "search"
          title: strings.t("nomatch")
          hint: strings.t("nomatch.hint").replace("%1", function() { return root.query.trim() })
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Flickable {
          id: list
          visible: !blank.visible && root.items.length > 0
          // The hover fill reaches 12 px past the text, so the list does too.
          x: -Style.space(12)
          width: parent.width + Style.space(24)
          // What the header, the footer and the gaps leave of the popup.
          readonly property real room: Style.space(504) - header.height - footer.implicitHeight - 2 * column.spacing
            - (undoRow.visible ? undoRow.height + column.spacing : 0)
          height: fitted
          contentWidth: width
          contentHeight: stack.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          // At rest the list ends at the end of a row, never through one.
          property real fitted: 0
          function fit() {
            if (stack.implicitHeight <= room) { fitted = stack.implicitHeight; return }
            var best = 0
            for (var i = 0; i < repeater.count; i++) {
              var row = repeater.itemAt(i)
              if (row && !row.label && row.y + row.height <= room) best = row.y + row.height
            }
            // One very long message can be taller than the list.
            fitted = best > room / 2 ? best : room
          }
          function refit() { Qt.callLater(fit) }
          onRoomChanged: refit()
          function reveal() {
            var row = repeater.itemAt(Model.indexOf(root.items, root.cursor))
            if (!row) return
            // The first row brings its section label along.
            var top = Model.step(root.items, root.cursor, -1) === root.cursor ? 0 : row.y
            if (top < contentY) contentY = top
            else if (row.y + row.height > contentY + height) contentY = Math.min(row.y, row.y + row.height - height)
          }

          Column {
            id: stack
            width: parent.width
            onImplicitHeightChanged: list.refit()

            Repeater {
              id: repeater
              // A count, not the array, so an update does not rebuild every row and lose the place.
              model: root.items.length
              onCountChanged: list.refit()

              delegate: Item {
                id: row
                required property int index
                readonly property var item: root.items[index] || ({ type: "section", id: "", name: "", ts: 0 })
                readonly property bool label: item.type === "section"
                readonly property bool group: item.type === "group"
                readonly property bool selected: !label && root.cursor === item.id
                readonly property bool hot: !label && (rowHover.hovered || selected)
                readonly property bool open: !label && !group && root.full[item.id] === true
                // Where the text starts: a mark takes 24 px, rows of a stack sit 24 px further in.
                readonly property int indent: Style.space(12) + Style.space(24) * (1 + (item.depth || 0))

                width: stack.width
                height: label ? (index === 0 ? Style.space(24) : Style.space(42))
                  : Math.max(Style.space(48), texts.implicitHeight + Style.space(12))

                ConduitSectionLabel {
                  visible: row.label
                  x: Style.space(12)
                  anchors.bottom: parent.bottom
                  text: row.label && row.item.name ? strings.t("section." + row.item.name) : ""
                  foreground: root.foreground
                  font.family: root.fontFamily
                }

                Rectangle {
                  visible: !row.label
                  anchors.fill: parent
                  radius: Style.space(12)
                  color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, row.hot ? 0.07 : 0)
                  border.width: row.selected ? 2 : 0
                  border.color: root.foreground
                  Behavior on color { ColorAnimation { duration: Style.duration(90) } }
                }

                HoverHandler { id: rowHover }
                MouseArea {
                  anchors.fill: parent
                  enabled: !row.label
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.activate(row.item)
                }

                Item {
                  visible: !row.label
                  anchors.left: parent.left
                  anchors.leftMargin: row.indent - Style.space(24)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(12)
                  height: width

                  ConduitStatusLED {
                    anchors.fill: parent
                    visible: row.item.fault === true
                    size: parent.width
                    ink: root.foreground
                    signal: root.urgent
                    state_: "fault"
                    ambient: root.opened && visible
                  }
                  ConduitDotIcon {
                    anchors.centerIn: parent
                    visible: row.group
                    name: row.item.expanded ? "chevron-down" : "chevron-right"
                    small: true
                    pitch: 2
                    lit: root.dim
                    unlit: "transparent"
                  }
                }

                Column {
                  id: texts
                  visible: !row.label
                  anchors.left: parent.left
                  anchors.leftMargin: row.indent
                  anchors.right: side.left
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter

                  Item {
                    width: parent.width
                    height: name.implicitHeight
                    Text {
                      id: name
                      textFormat: Text.PlainText
                      width: Math.min(implicitWidth, parent.width - (number.visible ? number.implicitWidth + Style.space(6) : 0))
                      elide: Text.ElideRight
                      text: row.label ? "" : row.group ? row.item.label : root.titleOf(row.item)
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      font.weight: row.item.fresh ? Font.DemiBold : Font.Normal
                    }
                    Text {
                      id: number
                      visible: row.group
                      anchors.left: name.right
                      anchors.leftMargin: Style.space(6)
                      anchors.baseline: name.baseline
                      textFormat: Text.PlainText
                      text: !row.group ? "" : row.item.unread > 0
                        ? strings.t("stack.new").arg(Commons.I18n.formatNumber(row.item.count)).arg(Commons.I18n.formatNumber(row.item.unread))
                        : Commons.I18n.formatNumber(row.item.count)
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                    }
                  }
                  Text {
                    id: detail
                    visible: text !== ""
                    textFormat: Text.PlainText
                    width: parent.width
                    wrapMode: row.group ? Text.NoWrap : Text.Wrap
                    maximumLineCount: row.group ? 1 : row.open ? 200 : 2
                    elide: Text.ElideRight
                    text: row.label ? "" : root.detailOf(row.item)
                    color: root.missing !== "" && root.missing === row.item.id ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                }

                Item {
                  id: side
                  visible: !row.label
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(66)
                  height: Style.space(36)

                  Text {
                    visible: !row.hot
                    anchors.right: dot.left
                    anchors.rightMargin: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: row.label ? "" : root.ageOf(row.item.ts)
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                  Rectangle {
                    id: dot
                    visible: !row.hot
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: Style.space(6)
                    height: width
                    radius: width / 2
                    color: row.item.fresh ? root.foreground : "transparent"
                    Accessible.role: Accessible.StaticText
                    Accessible.name: row.item.fresh ? strings.t("unread") : ""
                  }

                  Row {
                    visible: row.hot
                    anchors.right: parent.right
                    anchors.rightMargin: -(clearOne.width - Style.space(18)) / 2
                    anchors.verticalCenter: parent.verticalCenter
                    ConduitIconButton {
                      visible: !row.group && (row.open || detail.truncated)
                      icon: row.open ? "chevron-up" : "chevron-down"
                      tooltipText: strings.t(row.open ? "tip.less" : "tip.more")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      onClicked: root.fold(row.item, !row.open)
                    }
                    ConduitIconButton {
                      id: clearOne
                      icon: "close"
                      tooltipText: row.group ? strings.t("tip.clear.stack").replace("%1", function() { return row.item.label }) : strings.t("tip.clear")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      onClicked: root.clearItem(row.item)
                    }
                  }
                }
              }
            }
          }

          Rectangle {
            visible: list.contentHeight > list.height + 1
            parent: list
            anchors.right: parent.right
            width: Style.space(3)
            radius: width / 2
            height: Math.max(Style.space(24), list.height * list.visibleArea.heightRatio)
            y: list.contentHeight > list.height ? (list.height - height) * list.contentY / (list.contentHeight - list.height) : 0
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.24)
          }
        }

        Item {
          id: undoRow
          visible: root.cleared.length > 0
          width: parent.width
          height: Style.space(36)
          Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: strings.tn("cleared", root.cleared.length).arg(Commons.I18n.formatNumber(root.cleared.length))
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }
          ConduitButton {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("undo")
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.undo()
          }
        }

        ConduitToggleRow {
          id: footer
          width: parent.width
          title: strings.t("dnd")
          subtitle: strings.t(root.dndFailed ? "dnd.fail" : root.dnd ? "dnd.on" : "dnd.off")
          checked: root.dnd
          foreground: root.foreground
          fontFamily: root.fontFamily
          onToggled: root.toggleDnd()
        }
      }
    }
  }
}
