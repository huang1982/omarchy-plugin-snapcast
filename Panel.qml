import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Gate.js" as Gate

Panel {
  id: root
  moduleName: "huang.snapcast"
  ipcTarget: "huang.snapcast"

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property string service: "snapcast-push.service"
  readonly property string scriptPath: {
    var url = Qt.resolvedUrl("bin/snapcast-push").toString()
    return decodeURIComponent(url.replace(/^(file|qs):\/\//, ""))
  }
  readonly property string discoverScript: {
    var url = Qt.resolvedUrl("bin/snapcast-discover").toString()
    return decodeURIComponent(url.replace(/^(file|qs):\/\//, ""))
  }
  readonly property string host: {
    var value = String(setting("host", "127.0.0.1") || "")
    return /^[A-Za-z0-9._:-]+$/.test(value) ? value : "127.0.0.1"
  }
  readonly property int port: {
    var value = parseInt(setting("port", 5532), 10)
    return isFinite(value) && value >= 1 && value <= 65535 ? value : 5532
  }
  readonly property int webPort: {
    var value = parseInt(setting("webPort", 1780), 10)
    return isFinite(value) && value >= 1 && value <= 65535 ? value : 1780
  }

  property string mode: "system"
  property string target: ""
  property bool active: false
  property bool configurePending: false
  property string pendingHost: ""
  property string pendingPort: ""
  property string view: "sources"
  property string formHost: ""
  property string formPort: ""
  property string statusMessage: ""
  property bool showSnippet: false
  property bool discovering: false
  property var discovered: []
  property int cursor: 0

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string sourceLabel: root.mode === "app" && root.target !== ""
    ? root.target : strings.t("panel.system")
  readonly property string tooltip: root.active
    ? strings.t("tip.on").arg(root.sourceLabel) + " · " + strings.t("tip.hint")
    : strings.t("tip.off") + " · " + strings.t("tip.hint")
  readonly property string serverConfigSnippet: "[stream]\nsource = tcp://0.0.0.0:5532?name=Desktop&sampleformat=48000:16:2&codec=flac&chunk_ms=20\n"

  readonly property var nodes: Pipewire.nodes ? Pipewire.nodes.values : []
  readonly property var appNodes: {
    var list = []
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i]
      // Playback streams accept audio input and publish isSink: true.
      if (!n || !n.isStream || !n.isSink) continue
      var name = String(n.name || "")
      if (name === "" || name === "quickshell" || name.indexOf("omarchy_speaker_tuning") === 0) continue
      var label = String(n.applicationName || n.label || name)
      list.push({ name: name, label: label })
    }
    return list
  }
  readonly property var sourceRows: {
    var list = [
      { kind: "config", label: strings.t("config.title"), mark: "\uf013" },
      {
        kind: "toggle",
        mode: "",
        target: "",
        label: root.active ? strings.t("panel.stop") : strings.t("panel.start"),
        mark: root.active ? "󰓛" : "󰐊"
      }, {
        kind: "source",
        mode: "system",
        target: "",
        label: strings.t("panel.system"),
        mark: root.mode === "system" ? "●" : "○"
      }
    ]
    for (var i = 0; i < appNodes.length; i++) {
      var app = appNodes[i]
      list.push({
        kind: "source",
        mode: "app",
        target: app.name,
        label: app.label,
        mark: root.mode === "app" && root.target === app.name ? "●" : "○"
      })
    }
    return list
  }
  readonly property var settingsRows: {
    var list = [
      { kind: "save", label: strings.t("config.save"), mark: "󰐊" },
      {
        kind: "discover",
        label: root.discovering ? strings.t("config.searching") : strings.t("config.discover"),
        mark: "󰑓"
      }
    ]
    if (root.showSnippet) {
      list.push({ kind: "copy", label: strings.t("config.copy"), mark: "\uf0c5" })
    }
    for (var i = 0; i < discovered.length; i++) {
      var server = discovered[i]
      list.push({
        kind: "server",
        host: server.host,
        port: server.port,
        label: server.name + " · " + server.host + ":" + server.port,
        mark: "󰒍"
      })
    }
    list.push({ kind: "back", label: strings.t("config.back"), mark: "󰅖" })
    return list
  }
  readonly property var rows: root.view === "settings" ? root.settingsRows : root.sourceRows

  function syncSettings() {
    var value = String(setting("mode", "system") || "system")
    mode = value === "app" ? "app" : "system"
    target = mode === "app" ? String(setting("target", "") || "") : ""
  }

  // Writing the settings and restarting the service are one operation: the
  // restart happens only after the write succeeded, and a failed write is
  // reported instead of claiming the settings were saved (the stream would
  // otherwise keep running on the previous destination or source).
  property bool restartAfterConfigure: false
  // A Start pressed while the settings were still being written.
  property bool startAfterConfigure: false
  // The last settings write failed, so the service is still on the previous
  // configuration and a Start has to re-apply before it can run.
  property bool configDirty: false
  property string pendingStatus: ""

  function configure(newHost, newPort, restart) {
    var h = newHost !== undefined && newHost !== null && newHost !== "" ? newHost : host
    var p = newPort !== undefined && newPort !== null && newPort !== "" ? newPort : port
    if (restart === true) restartAfterConfigure = true
    if (configureProc.running) {
      configurePending = true
      pendingHost = h
      pendingPort = p
      return
    }
    configureProc.command = [scriptPath, "configure", h, String(p), mode, target]
    configureProc.running = true
  }

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  // Start waits for the selected settings to be applied. A write still in
  // flight defers it, and a write that failed is retried first: otherwise the
  // service comes up streaming the old source or sending audio to the old
  // destination. Stop is never gated.
  function startService() {
    // Not gated on active: the status is refreshed asynchronously, so a Start
    // right after a stop would otherwise see a stale true and never run.
    if (actionProc.running) return
    actionProc.command = ["systemctl", "--user", "start", service]
    actionProc.running = true
  }

  function toggle() {
    if (actionProc.running) return
    if (active) {
      actionProc.command = ["systemctl", "--user", "stop", service]
      actionProc.running = true
      return
    }
    var gate = Gate.startGate({
      running: configureProc.running || configurePending || persistHostProc.running || persistPortProc.running,
      dirty: configDirty
    })
    if (gate === "wait") {
      startAfterConfigure = true
      pendingStatus = ""
      statusMessage = strings.t("config.waiting")
      return
    }
    if (gate === "reapply") {
      startAfterConfigure = true
      configure(undefined, undefined, false)
      return
    }
    startService()
  }

  function openWeb() {
    Qt.openUrlExternally("http://" + host + ":" + webPort + "/")
  }

  function openSettings() {
    formHost = host
    formPort = String(port)
    statusMessage = ""
    showSnippet = false
    view = "settings"
    cursor = 0
  }

  function saveConfig() {
    var h = String(formHost || "").trim()
    var p = parseInt(formPort, 10)
    if (!/^[A-Za-z0-9._:-]+$/.test(h) || !isFinite(p) || p < 1 || p > 65535) {
      statusMessage = strings.t("config.invalid")
      return
    }
    if (!persistHostProc.running) {
      persistHostProc.command = ["omarchy-bar", "set", "huang.snapcast", "host", h]
      persistHostProc.running = true
    }
    if (!persistPortProc.running) {
      persistPortProc.command = ["omarchy-bar", "set", "huang.snapcast", "port", String(p)]
      persistPortProc.running = true
    }
    // Reported once the write and the restart both succeeded.
    pendingStatus = strings.t("config.saved").arg(h + ":" + p)
    configure(h, p, true)
  }

  function discover() {
    if (discoverProc.running) return
    discovering = true
    statusMessage = strings.t("config.searching")
    discoverProc.running = true
  }

  function copySnippet() {
    if (copyProc.running) return
    copyProc.command = ["wl-copy", root.serverConfigSnippet]
    copyProc.running = true
    statusMessage = strings.t("config.copied")
  }

  function moveCursor(delta) {
    if (rows.length === 0) return
    cursor = ((cursor + delta) % rows.length + rows.length) % rows.length
  }

  function activate(index) {
    var row = rows[index]
    if (!row) return
    if (root.view === "settings") {
      if (row.kind === "save") root.saveConfig()
      else if (row.kind === "discover") root.discover()
      else if (row.kind === "copy") root.copySnippet()
      else if (row.kind === "server") {
        root.formHost = row.host
        root.formPort = String(row.port)
        root.saveConfig()
      } else if (row.kind === "back") {
        root.view = "sources"
        root.cursor = 0
        root.statusMessage = ""
      }
      return
    }
    if (row.kind === "toggle") toggle()
    else if (row.kind === "config") root.openSettings()
    else select(row.mode, row.target)
  }

  function select(modeName, targetName) {
    mode = modeName === "app" && targetName !== "" ? "app" : "system"
    target = mode === "app" ? targetName : ""
    if (!persistModeProc.running) {
      persistModeProc.command = ["omarchy-bar", "set", "huang.snapcast", "mode", mode]
      persistModeProc.running = true
    }
    if (!persistTargetProc.running) {
      persistTargetProc.command = ["omarchy-bar", "set", "huang.snapcast", "target", target]
      persistTargetProc.running = true
    }
    // The restart waits for the settings write (see configureProc.onExited).
    pendingStatus = ""
    configure(host, port, true)
    close()
  }

  onSettingsChanged: root.syncSettings()
  onModeChanged: root.configure()
  onTargetChanged: root.configure()
  onHostChanged: root.configure()
  onPortChanged: root.configure()

  Component.onCompleted: {
    root.syncSettings()
    root.configure()
    root.refresh()
  }

  PwObjectTracker { objects: root.nodes }

  Process {
    id: configureProc
    command: [root.scriptPath, "configure", root.host, String(root.port), root.mode, root.target]
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        // Never restart or start on stale settings, and never report success.
        root.restartAfterConfigure = false
        root.startAfterConfigure = false
        root.configDirty = true
        root.configurePending = false
        root.pendingStatus = ""
        root.statusMessage = strings.t("config.writeFailed")
        return
      }
      // The write landed, so the service and the settings agree again.
      root.configDirty = false
      if (root.configurePending) {
        root.configurePending = false
        var h = root.pendingHost
        var p = root.pendingPort
        root.pendingHost = ""
        root.pendingPort = ""
        root.configure(h, p)
        return
      }
      var wantRestart = root.restartAfterConfigure
      var wantStart = root.startAfterConfigure
      root.restartAfterConfigure = false
      root.startAfterConfigure = false
      if (wantRestart && root.active) {
        actionProc.command = ["systemctl", "--user", "restart", root.service]
        actionProc.running = true
        return
      }
      if (root.pendingStatus !== "") {
        root.statusMessage = root.pendingStatus
        root.pendingStatus = ""
      }
      // A Start that waited for this write runs now, on the settings it just
      // applied.
      if (wantStart) root.startService()
    }
  }

  Process {
    id: discoverProc
    command: [root.discoverScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var list = []
        try {
          var parsed = JSON.parse(String(text || "").trim())
          if (parsed instanceof Array) list = parsed
        } catch (error) {
          list = []
        }
        var clean = []
        for (var i = 0; i < list.length && clean.length < 12; i++) {
          var item = list[i]
          if (!item) continue
          var h = String(item.host || "")
          var p = parseInt(item.port, 10)
          if (!/^[A-Za-z0-9._:-]+$/.test(h) || !isFinite(p) || p < 1 || p > 65535) continue
          clean.push({ host: h, port: p, name: String(item.name || h).slice(0, 80) })
        }
        root.discovered = clean
        root.discovering = false
        root.showSnippet = clean.length === 0
        root.statusMessage = clean.length
          ? strings.t("config.found").arg(clean.length)
          : strings.t("config.noTcp")
      }
    }
  }

  Process {
    id: copyProc
    command: ["wl-copy", root.serverConfigSnippet]
  }

  Process {
    id: persistHostProc
    command: ["omarchy-bar", "set", "huang.snapcast", "host", root.host]
  }

  Process {
    id: persistPortProc
    command: ["omarchy-bar", "set", "huang.snapcast", "port", String(root.port)]
  }

  Process {
    id: persistModeProc
    command: ["omarchy-bar", "set", "huang.snapcast", "mode", root.mode]
  }

  Process {
    id: persistTargetProc
    command: ["omarchy-bar", "set", "huang.snapcast", "target", root.target]
  }

  Process {
    id: statusProc
    command: ["systemctl", "--user", "is-active", root.service]
    onExited: function(exitCode) { root.active = exitCode === 0 }
  }

  Process {
    id: actionProc
    onExited: function(exitCode) {
      if (root.pendingStatus !== "") {
        root.statusMessage = exitCode === 0
          ? root.pendingStatus
          : strings.t("config.restartFailed")
        root.pendingStatus = ""
      }
      root.refresh()
    }
  }

  Timer {
    interval: 2000
    running: true
    repeat: true
    onTriggered: root.refresh()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.active ? "󱜠" : "󱜡"
    active: root.active
    slotSize: Style.bar.statusSlot
    tooltipText: root.tooltip
    onPressed: function(button) {
      if (button === Qt.RightButton) root.open()
      else if (button === Qt.MiddleButton) root.openWeb()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: popup
    owner: root
    anchorItem: button
    bar: root.bar
    open: root.opened
    focusTarget: keys
    contentWidth: popup.fittedContentWidth(Style.space(400))
    contentHeight: popup.fittedContentHeight(keys.implicitHeight, Style.space(560))

    PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      implicitHeight: column.implicitHeight + Style.space(16)
      blocked: root.view === "settings" && (hostField.activeFocus || portField.activeFocus)
      onMoveRequested: function(dx, dy) { if (dy !== 0) root.moveCursor(dy) }
      onActivateRequested: root.activate(root.cursor)
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (root.view === "sources" && (t === "s" || t === "S")) root.toggle()
      }

      Column {
        id: column
        anchors.fill: parent
        anchors.margins: Style.space(8)
        spacing: Style.space(4)

        Text {
          textFormat: Text.PlainText
          text: root.view === "settings" ? strings.t("config.title") : strings.t("panel.title")
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.weight: Font.Medium
        }

        Text {
          visible: root.view === "sources"
          textFormat: Text.PlainText
          text: strings.t("panel.apps")
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Item {
          visible: root.view === "settings"
          width: column.width
          height: visible ? hostLabel.implicitHeight + hostField.implicitHeight + portLabel.implicitHeight + portField.implicitHeight + Style.space(12) : 0

          Text {
            id: hostLabel
            textFormat: Text.PlainText
            text: strings.t("config.host")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            anchors.top: parent.top
            anchors.left: parent.left
          }

          TextField {
            id: hostField
            width: parent.width
            text: root.formHost
            placeholderText: "127.0.0.1"
            foreground: root.foreground
            font.family: root.fontFamily
            anchors.top: hostLabel.bottom
            anchors.topMargin: Style.space(2)
            anchors.left: parent.left
            onTextChanged: root.formHost = text
          }

          Text {
            id: portLabel
            textFormat: Text.PlainText
            text: strings.t("config.port")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            anchors.top: hostField.bottom
            anchors.topMargin: Style.space(6)
            anchors.left: parent.left
          }

          TextField {
            id: portField
            width: parent.width
            text: root.formPort
            placeholderText: "5532"
            foreground: root.foreground
            font.family: root.fontFamily
            anchors.top: portLabel.bottom
            anchors.topMargin: Style.space(2)
            anchors.left: parent.left
            onTextChanged: root.formPort = text
          }
        }

        Text {
          visible: root.view === "settings" && root.showSnippet
          textFormat: Text.PlainText
          text: root.serverConfigSnippet
          color: root.foreground
          font.family: "monospace"
          font.pixelSize: Style.font.bodySmall
          width: column.width
          wrapMode: Text.Wrap
        }

        Repeater {
          model: root.rows
          delegate: Item {
            width: column.width
            height: rowText.implicitHeight + Style.space(10)

            Rectangle {
              anchors.fill: parent
              color: index === root.cursor
                ? Style.selectedFillFor(root.foreground, Commons.Color.accent)
                : "transparent"
              radius: Style.space(4)
            }

            Text {
              id: rowText
              textFormat: Text.PlainText
              text: modelData.mark + "  " + modelData.label
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              anchors.left: parent.left
              anchors.leftMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideRight
              width: parent.width - Style.space(12)
            }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: root.cursor = index
              onClicked: root.activate(index)
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          text: root.view === "settings" && root.statusMessage !== ""
            ? root.statusMessage
            : strings.t("panel.status").arg(root.sourceLabel)
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }
}
