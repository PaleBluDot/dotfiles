import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// Personal settings bar widget. For now: what closing the lid does, with one
// switch per situation (docked / plugged in / on battery). On = stay awake.
// Bar icon: a cog; more personal settings will join the lid switches here.
// Reading needs no root; a switch runs the root-owned helper with pkexec, and
// the polkit rule 50-lid-power-toggle.rules lets it run with no password.
Panel {
  id: root
  moduleName: "pale.settings"
  ipcTarget: "pale.settings"
  manageIpc: false

  readonly property string helper: "/usr/local/sbin/lid-power-toggle"
  readonly property int refreshIntervalSec: {
    var n = Number(settings && settings.refreshIntervalSec)
    return isFinite(n) && n >= 5 ? n : 30
  }

  // One line each: docked, plugged-in and battery values, logind's Docked flag,
  // and 1 if any mains adapter is online.
  readonly property string statusScript:
    "for k in HandleLidSwitchDocked HandleLidSwitchExternalPower HandleLidSwitch Docked; do " +
    "busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager $k; done; " +
    "p=0; for d in /sys/class/power_supply/*; do " +
    "[ \"$(cat \"$d/type\" 2>/dev/null)\" = Mains ] && [ \"$(cat \"$d/online\" 2>/dev/null)\" = 1 ] && p=1; done; echo $p"

  readonly property var rowDefs: [
    { key: "docked", label: "Docked" },
    { key: "power", label: "Plugged in" },
    { key: "battery", label: "On battery" }
  ]

  property bool loaded: false
  property var awake: ({ docked: false, power: false, battery: false })
  property bool docked: false
  property bool onPower: false
  property string busyKey: ""
  property string lastError: ""
  property bool cursorActive: false
  property int cursorIndex: 0

  readonly property string activeKey: docked ? "docked" : onPower ? "power" : "battery"

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  function refresh() {
    if (statusProcess.running) return
    statusProcess.running = true
  }

  function apply(raw) {
    var l = String(raw).trim().split("\n")
    if (l.length < 5) { lastError = "Could not read the lid settings"; return }
    function ignored(line) { return line.indexOf("\"ignore\"") !== -1 }
    var battery = ignored(l[2])
    // An unset plugged-in value ("") means logind uses the battery one.
    var power = l[1].indexOf("\"\"") !== -1 ? battery : ignored(l[1])
    awake = { docked: ignored(l[0]), power: power, battery: battery }
    docked = l[3].indexOf("true") !== -1
    onPower = l[4].trim() === "1"
    lastError = ""
    loaded = true
  }

  function flip(key) {
    if (toggleProcess.running) return
    busyKey = key
    toggleProcess.command = ["pkexec", root.helper, key, "toggle"]
    toggleProcess.running = true
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
    cursorActive = false
    cursorIndex = 0
    refresh()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  Component.onCompleted: refresh()

  Timer {
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: true
    onTriggered: root.refresh()
  }

  Process {
    id: statusProcess
    running: false
    command: ["sh", "-c", root.statusScript]
    stdout: StdioCollector { id: statusStdout; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) root.apply(statusStdout.text)
      else root.lastError = "Could not read the lid settings"
    }
  }

  // pkexec exits 126 when the password prompt is dismissed.
  Process {
    id: toggleProcess
    running: false
    command: []
    onExited: function(exitCode) {
      if (exitCode === 126) root.lastError = "Cancelled"
      else if (exitCode !== 0) root.lastError = "Change failed (exit " + exitCode + ")"
      root.busyKey = ""
      root.refresh()
    }
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.refresh(); return "ok" }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰒓"
    tooltipText: "Pale Settings"
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) root.refresh()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(280))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(300))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        if (dy !== 0) root.cursorIndex = Math.max(0, Math.min(root.rowDefs.length - 1, root.cursorIndex + dy))
      }
      onActivateRequested: if (root.cursorActive) root.flip(root.rowDefs[root.cursorIndex].key)
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) { if (t === "r" || t === "R") root.refresh() }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(16)

        // ---------- Hero ----------
        PanelHero {
          width: parent.width
          title: "Pale Settings"
          meta: !root.loaded ? "Loading…"
            : (root.docked ? "Docked" : "No external monitor") + " · " + (root.onPower ? "plugged in" : "on battery")
          foreground: root.foreground
          fontFamily: root.fontFamily
          iconComponent: Component {
            Text {
              text: "󰒓"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
            }
          }
        }

        // ---------- Lid closed ----------
        PanelSeparator { foreground: root.foreground }

        Column {
          width: parent.width
          spacing: Style.space(12)

          PanelSectionHeader {
            text: "LID CLOSED: STAY AWAKE"
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Column {
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: root.rowDefs

              CursorSurface {
                id: row
                required property var modelData
                required property int index
                readonly property bool isActive: root.loaded && root.activeKey === modelData.key

                width: column.width
                hasCursor: root.cursorActive && root.cursorIndex === index
                foreground: root.foreground
                implicitHeight: rowContent.implicitHeight + Style.space(8)

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onEntered: { root.cursorActive = true; root.cursorIndex = row.index }
                  onClicked: root.flip(row.modelData.key)
                }

                RowLayout {
                  id: rowContent
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(6)
                  anchors.rightMargin: Style.space(6)
                  spacing: Style.space(6)

                  Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    text: row.modelData.label + (row.isActive ? "  · now" : "")
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: row.isActive
                    elide: Text.ElideRight
                  }

                  ToggleSwitch {
                    checked: !!root.awake[row.modelData.key]
                    busy: root.busyKey === row.modelData.key
                    interactive: false
                    foreground: root.foreground
                    trackHeight: 16
                    Layout.alignment: Qt.AlignVCenter
                  }
                }
              }
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: root.lastError !== "" || root.busyKey !== ""
          width: parent.width
          text: root.busyKey !== "" ? "Waiting for password…" : root.lastError
          color: root.busyKey !== "" ? root.dim : root.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          leftPadding: Style.space(6)
          wrapMode: Text.WordWrap
        }
      }
    }
  }
}
