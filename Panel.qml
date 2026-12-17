import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "StatusModel.js" as StatusModel

// Grouped quick settings: one popup that replaces the separate audio,
// bluetooth, network, monitor and power buttons on the bar.
Panel {
  id: root
  moduleName: "io.github.nhatsondinh.control-center"
  ipcTarget: "io.github.nhatsondinh.control-center"
  // The bar widget owns the ShellIpc target, so only one handler exists.
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property color fg: bar ? bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // ---- Live state (all from services already loaded by the shell) ----------
  readonly property var battery: UPower.displayDevice
  readonly property bool batteryPresent: StatusModel.batteryPresent(battery)
  readonly property var upowerStates: ({
    Charging: UPowerDeviceState.Charging,
    Discharging: UPowerDeviceState.Discharging,
    FullyCharged: UPowerDeviceState.FullyCharged,
    PendingCharge: UPowerDeviceState.PendingCharge
  })
  readonly property int batteryPercent: batteryPresent ? Math.round(StatusModel.batteryFraction(battery) * 100) : 0
  readonly property string batteryGlyph: StatusModel.batteryIcon(battery, UPower.onBattery, upowerStates)
  readonly property string batteryDetail: StatusModel.batteryDetail(battery, UPower.onBattery, upowerStates)

  readonly property bool wifiOn: Networking.wifiEnabled
  readonly property var wifiDevice: findWifiDevice()
  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool bluetoothOn: !!(adapter && adapter.enabled)

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property var audioOutputs: {
    var nodes = Pipewire.nodes ? Pipewire.nodes.values : []
    var outputs = []
    for (var i = 0; i < nodes.length; i++) {
      var node = nodes[i]
      if (node && node.isSink && !node.isStream && node.audio) outputs.push(node)
    }
    return outputs
  }
  readonly property bool hasAudio: !!(sink && sink.audio)
  readonly property real volume: hasAudio ? sink.audio.volume : 0
  readonly property bool muted: hasAudio ? sink.audio.muted : false

  // Night light state is read/written via hyprctl (see refreshStates/toggleNightlight).
  // Third-party plugins cannot access the built-in nightlight service on 4.6+.
  property bool nightlightOn: false

  // ---- Power profile -------------------------------------------------------
  property var profiles: []
  property string activeProfile: ""

  readonly property string quietPath: Quickshell.env("HOME") + "/.local/state/omarchy/notifications/quiet.json"
  readonly property string awakePath: Quickshell.env("HOME") + "/.local/state/omarchy/indicators/stay-awake"

  property bool dnd: false
  property bool stayAwake: false
  property int brightnessPercent: 0
  property var now: new Date()
  property double lastDndMs: 0
  property double lastAwakeMs: 0

  // ---- Page state: main | wifi | bluetooth --------------------------------
  property string page: "main"
  property bool audioOutputPickerOpen: false
  property var wifiRows: []
  property string passwordSsid: ""
  property string passwordText: ""
  property var wifiScanDevice: null
  property var btScanAdapter: null
  property bool owesBtDiscovery: false

  readonly property var btDevices: Bluetooth.devices ? Bluetooth.devices.values : []
  readonly property var btRows: bluetoothRows(btDevices)

  Timer {
    interval: 1000
    running: root.opened
    repeat: true
    onTriggered: root.now = new Date()
  }

  // File-backed toggles are polled only while the panel is open. QS_DISABLE_FILE_WATCHER
  // is set in this shell, and these files are also written by the CLI.
  Timer {
    id: statePoll
    interval: 4000
    running: root.opened
    repeat: true
    onTriggered: refreshStates()
  }

  Timer {
    id: wifiPoll
    interval: 3000
    running: root.opened && root.page === "wifi"
    repeat: true
    onTriggered: syncWifiRows()
  }

  Timer {
    id: refreshTimer
    interval: 400
    onTriggered: refreshStates()
  }

  function refreshStates() {
    if (!dndProc.running) dndProc.running = true
    if (!awakeProc.running) awakeProc.running = true
    if (!nightlightProc.running) nightlightProc.running = true
    if (!brightnessProc.running) brightnessProc.running = true
  }

  Process {
    id: dndProc
    command: ["grep", "-Eq", "\"dnd\"[[:space:]]*:[[:space:]]*true", root.quietPath]
    onExited: function(code) { root.dnd = code === 0 }
  }

  Process {
    id: awakeProc
    command: ["test", "-f", root.awakePath]
    onExited: function(code) { root.stayAwake = code === 0 }
  }

  Process {
    id: nightlightProc
    command: ["bash", "-lc", "omarchy-toggle-nightlight --status 2>/dev/null || true"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var data = JSON.parse((this.text || "").trim())
          root.nightlightOn = data.enabled === true
        } catch (e) {
          // keep last known state on parse failure
        }
      }
    }
  }

  Process {
    id: brightnessProc
    command: ["brightnessctl", "info"]
    stdout: StdioCollector {
      onStreamFinished: {
        var match = /\((\d+)%\)/.exec(this.text || "")
        if (match) root.brightnessPercent = Number(match[1])
      }
    }
  }

  Process {
    id: profilesProc
    command: ["omarchy-powerprofiles-list", "--active-state"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.updateProfiles(this.text)
    }
  }

  Process {
    id: profileSetProc
    command: []
    onExited: function(code) {
      // Re-list whether the set succeeded or not, so the row shows the truth.
      if (!profilesProc.running) profilesProc.running = true
    }
  }

  Connections {
    target: PowerProfiles
    function onProfileChanged() {
      root.activeProfile = root.powerProfileName(PowerProfiles.profile)
    }
  }

  // ---- Wi-Fi lists ---------------------------------------------------------
  // Prefer the connected station when more than one Wi-Fi NIC is present.
  function findWifiDevice() {
    var devices = Networking.devices ? Networking.devices.values : []
    var fallback = null
    for (var i = 0; i < devices.length; i++) {
      var device = devices[i]
      if (!device || device.type !== DeviceType.Wifi) continue
      if (device.connected) return device
      if (!fallback) fallback = device
    }
    return fallback
  }

  // Rows hold primitives only: a live WifiNetwork wrapper can be destroyed by
  // a scan while a delegate is still incubating.
  function syncWifiRows() {
    var wd = root.wifiDevice
    var nets = wd && wd.networks ? wd.networks.values : []
    var rows = []
    for (var i = 0; i < nets.length; i++) {
      var net = nets[i]
      if (!net) continue
      rows.push({
        ssid: net.name || "",
        signal: Math.round((net.signalStrength || 0) * 100),
        security: net.security,
        known: !!net.known,
        connected: !!net.connected
      })
    }
    rows.sort(function(a, b) {
      if (a.connected !== b.connected) return a.connected ? -1 : 1
      if (a.known !== b.known) return a.known ? -1 : 1
      return b.signal - a.signal
    })
    root.wifiRows = rows
  }

  function networkForSsid(ssid) {
    var wd = root.wifiDevice
    var nets = wd && wd.networks ? wd.networks.values : []
    for (var i = 0; i < nets.length; i++)
      if (nets[i] && (nets[i].name || "") === ssid) return nets[i]
    return null
  }

  function wifiGlyph(signal) {
    if (signal >= 80) return "󰤨"
    if (signal >= 60) return "󰤥"
    if (signal >= 35) return "󰤢"
    return signal > 0 ? "󰤟" : "󰤫"
  }

  function needsPassword(row) {
    if (!row) return false
    if (row.known || row.connected) return false
    return row.security !== WifiSecurityType.Open && row.security !== WifiSecurityType.Owe
  }

  function selectWifi(row) {
    var net = networkForSsid(row.ssid)
    if (!net) return
    if (row.connected) { net.disconnect(); return }
    if (needsPassword(row)) {
      root.passwordSsid = row.ssid
      root.passwordText = ""
      return
    }
    net.connect()
  }

  function submitWifiPassword() {
    if (root.passwordSsid === "" || root.passwordText.length === 0) return
    var net = networkForSsid(root.passwordSsid)
    if (net) net.connectWithPsk(root.passwordText)
    root.passwordSsid = ""
    root.passwordText = ""
  }

  // ---- Bluetooth lists -----------------------------------------------------
  function bluetoothRows(devices) {
    var list = devices || []
    var connected = [], known = [], discovered = []
    for (var i = 0; i < list.length; i++) {
      var d = list[i]
      if (!d || !(d.name || d.deviceName)) continue
      var row = {
        address: d.address || "",
        name: d.name || d.deviceName,
        connected: !!d.connected,
        known: !!(d.paired || d.bonded || d.trusted)
      }
      if (row.connected) connected.push(row)
      else if (row.known) known.push(row)
      else discovered.push(row)
    }
    return connected.concat(known, discovered).slice(0, 12)
  }

  function deviceForAddress(address) {
    var list = root.btDevices
    for (var i = 0; i < list.length; i++)
      if (list[i] && (list[i].address || "") === address) return list[i]
    return null
  }

  function selectBluetooth(row) {
    var d = deviceForAddress(row.address)
    if (!d) return
    if (row.connected) {
      if (d.disconnect) d.disconnect()
      Quickshell.execDetached(["omarchy-bluetooth-device", "disconnect", row.address])
      return
    }
    var action = (d.paired || d.bonded || d.trusted) ? "connect" : "pair"
    Quickshell.execDetached(["omarchy-bluetooth-device", action, row.address])
  }

  // Scanning is on only while the matching page is open. We stop only what we
  // started, so another client's discovery session is left alone.
  function updateScanners() {
    var wd = root.wifiDevice
    if (root.wifiScanDevice && root.wifiScanDevice !== wd)
      root.wifiScanDevice.scannerEnabled = false
    root.wifiScanDevice = wd
    if (wd) wd.scannerEnabled = root.page === "wifi" && root.wifiOn

    var wantBt = root.page === "bluetooth" && root.bluetoothOn
    var ad = root.adapter
    if (!wantBt || !ad) {
      if (root.owesBtDiscovery && ad && ad.discovering) ad.discovering = false
      root.owesBtDiscovery = false
    } else if (!ad.discovering) {
      ad.discovering = true
      root.owesBtDiscovery = true
    }
  }

  // ---- Quick toggles -------------------------------------------------------
  function toggleWifi() { Networking.wifiEnabled = !Networking.wifiEnabled }

  function toggleBluetooth() {
    if (!root.adapter) return
    Quickshell.execDetached(["omarchy-bluetooth-power", root.bluetoothOn ? "off" : "on"])
  }

  function toggleNightlight() {
    root.nightlightOn = !root.nightlightOn
    Quickshell.execDetached(["omarchy-toggle-nightlight"])
    refreshTimer.restart()
  }

  function toggleDnd() {
    var at = Date.now()
    if (at - root.lastDndMs < 500) return
    root.lastDndMs = at
    root.dnd = !root.dnd
    Quickshell.execDetached(["/usr/bin/omarchy-toggle-notification-silencing"])
    refreshTimer.restart()
  }

  function toggleAwake() {
    var at = Date.now()
    if (at - root.lastAwakeMs < 500) return
    root.lastAwakeMs = at
    root.stayAwake = !root.stayAwake
    Quickshell.execDetached(["/usr/bin/omarchy-toggle-idle"])
    refreshTimer.restart()
  }

  function setVolume(value) {
    if (!root.hasAudio) return
    root.sink.audio.volume = Math.max(0, Math.min(1.5, value))
  }

  function toggleMute() {
    if (root.hasAudio) root.sink.audio.muted = !root.sink.audio.muted
  }

  function selectAudioOutput(node) {
    if (node && node.isSink && !node.isStream) {
      Pipewire.preferredDefaultAudioSink = node
      root.audioOutputPickerOpen = false
    }
  }

  function setBrightness(value) {
    var percent = Math.max(0, Math.min(100, Math.round(value)))
    root.brightnessPercent = percent
    Quickshell.execDetached(["omarchy", "brightness", "display", percent + "%"])
  }

  // ---- Power profile -------------------------------------------------------
  function powerProfileName(profile) {
    switch (profile) {
      case PowerProfile.PowerSaver: return "power-saver"
      case PowerProfile.Performance: return "performance"
      default: return "balanced"
    }
  }

  function updateProfiles(raw) {
    var parsed = StatusModel.parseProfiles(raw)
    // Keep the last known list across a transient empty answer.
    if (parsed.profiles.length === 0) return
    root.profiles = parsed.profiles
    if (parsed.activeProfile !== "") root.activeProfile = parsed.activeProfile
  }

  function refreshProfiles() {
    if (!profilesProc.running) profilesProc.running = true
  }

  function setPowerProfile(profile) {
    if (!profile || profileSetProc.running || profile === root.activeProfile) return
    // Reflect the choice immediately; the exit handler reconciles with the
    // daemon in case the profile was unavailable or failed to apply.
    root.activeProfile = profile
    profileSetProc.command = [
      "omarchy-powerprofiles-set",
      UPower.onBattery ? "battery" : "ac",
      profile
    ]
    profileSetProc.running = true
  }

  function lock() {
    root.close()
    Quickshell.execDetached(["omarchy-system-lock"])
  }

  Component.onCompleted: {
    refreshStates()
    syncWifiRows()
  }

  Component.onDestruction: {
    if (root.wifiScanDevice) root.wifiScanDevice.scannerEnabled = false
    if (root.owesBtDiscovery && root.adapter && root.adapter.discovering)
      root.adapter.discovering = false
  }

  onOpenedChanged: {
    if (root.opened) {
      root.now = new Date()
      refreshStates()
      syncWifiRows()
      refreshProfiles()
    } else {
      root.page = "main"
      root.passwordSsid = ""
      root.passwordText = ""
    }
    updateScanners()
  }

  onPageChanged: {
    if (root.page === "wifi") syncWifiRows()
    updateScanners()
  }
  onWifiOnChanged: updateScanners()
  onBluetoothOnChanged: updateScanners()
  onAdapterChanged: updateScanners()

  component QuickTile: Button {
    id: tile
    required property string glyph
    required property string caption
    required property bool lit
    required property var run
    property var secondary: null

    width: (tiles.width - tiles.spacing) / 2
    bordered: true
    selected: tile.lit
    iconText: tile.glyph
    text: tile.caption
    foreground: root.fg
    fontFamily: root.fontFamily
    onClicked: tile.run()
    onRightClicked: if (tile.secondary) tile.secondary()
  }

  // ---- Popup content -------------------------------------------------------
  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(340))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      implicitHeight: contentColumn.implicitHeight
      anchors.fill: parent
      onCloseRequested: {
        if (root.page !== "main") root.page = "main"
        else root.close()
      }

      Column {
        id: contentColumn
        width: parent.width
        spacing: Style.space(12)

        // Header: back button on subpages, clock and battery on the right.
        Item {
          width: parent.width
          implicitHeight: Math.max(headerLeft.implicitHeight, headerRight.implicitHeight)

          Row {
            id: headerLeft
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(8)

            Button {
              visible: root.page !== "main"
              width: Style.space(34)
              iconText: "󰅂"
              text: ""
              foreground: root.fg
              fontFamily: root.fontFamily
              onClicked: root.page = "main"
            }

            Column {
              spacing: Style.space(1)

              Text {
                textFormat: Text.PlainText
                text: Qt.formatTime(root.now, "HH:mm")
                color: root.fg
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
                font.bold: true
              }

              Text {
                textFormat: Text.PlainText
                text: Qt.formatDate(root.now, Qt.locale(Commons.I18n.formatLocale), "ddd, dd MMM")
                color: Qt.darker(root.fg, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }

          Column {
            id: headerRight
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(1)

            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              textFormat: Text.PlainText
              text: root.batteryPresent ? (root.batteryGlyph + "  " + root.batteryPercent + "%") : "--"
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              textFormat: Text.PlainText
              text: root.batteryDetail
              color: Qt.darker(root.fg, 1.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }

        PanelSeparator { foreground: root.fg }

        Loader {
          width: parent.width
          sourceComponent: root.page === "wifi" ? wifiPage
            : (root.page === "bluetooth" ? bluetoothPage : mainPage)
        }
      }
    }
  }

  Component {
    id: mainPage

    Column {
      width: parent.width
      spacing: Style.space(12)

      Grid {
        id: tiles
        width: parent.width
        columns: 2
        spacing: Style.space(8)

        QuickTile {
          glyph: root.wifiOn ? "󰤨" : "󰤫"
          caption: "Wi-Fi"
          lit: root.wifiOn
          run: function() { root.page = "wifi" }
          secondary: function() { root.toggleWifi() }
        }

        QuickTile {
          glyph: "󰊨"
          caption: "Bluetooth"
          lit: root.bluetoothOn
          run: function() { root.page = "bluetooth" }
          secondary: function() { root.toggleBluetooth() }
        }

        QuickTile {
          glyph: "󰔎"
          caption: "Night Light"
          lit: root.nightlightOn
          run: function() { root.toggleNightlight() }
        }

        QuickTile {
          glyph: "󰂛"
          caption: "Do Not Disturb"
          lit: root.dnd
          run: function() { root.toggleDnd() }
        }

        QuickTile {
          glyph: ""
          caption: "Stay Awake"
          lit: root.stayAwake
          run: function() { root.toggleAwake() }
        }

        QuickTile {
          glyph: "󰌾"
          caption: "Lock"
          lit: false
          run: function() { root.lock() }
        }
      }

      Text {
        textFormat: Text.PlainText
        text: "Wi-Fi / Bluetooth: left click to choose · right click to toggle"
        color: Qt.darker(root.fg, 1.5)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        wrapMode: Text.Wrap
        width: parent.width
      }

      PanelSeparator { foreground: root.fg }

      Column {
        width: parent.width
        spacing: Style.space(10)

        Row {
          width: parent.width
          spacing: Style.space(8)

          Button {
            id: muteButton
            width: Style.space(34)
            anchors.verticalCenter: parent.verticalCenter
            iconText: StatusModel.volumeIcon(root.volume, root.muted)
            text: ""
            foreground: root.fg
            fontFamily: root.fontFamily
            tooltipText: root.sink ? String(root.sink.description || root.sink.nickname || root.sink.name || "Audio output") : "Audio output"
            onClicked: root.toggleMute()
          }

          Button {
            width: Style.space(22)
            anchors.verticalCenter: parent.verticalCenter
            iconText: root.audioOutputPickerOpen ? "󰅃" : "󰅀"
            iconSize: Style.font.caption
            text: ""
            foreground: root.fg
            fontFamily: root.fontFamily
            tooltipText: "Choose audio output"
            selected: root.audioOutputPickerOpen
            onClicked: root.audioOutputPickerOpen = !root.audioOutputPickerOpen
          }

          PanelSlider {
            width: parent.width - parent.spacing * 2 - Style.space(56)
            anchors.verticalCenter: parent.verticalCenter
            bar: root.bar
            minimum: 0
            maximum: 1.5
            step: 0.01
            value: root.volume
            onMoved: function(value) { root.setVolume(value) }
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(4)
          visible: root.audioOutputPickerOpen

          Repeater {
            model: root.audioOutputs

            Button {
              required property var modelData
              width: parent.width
              bordered: true
              selected: root.sink === modelData
              iconText: selected ? "󰄬" : "󰓃"
              text: String(modelData.description || modelData.nickname || modelData.name || "Audio output")
              foreground: root.fg
              fontFamily: root.fontFamily
              onClicked: root.selectAudioOutput(modelData)
            }
          }

          Text {
            visible: root.audioOutputs.length === 0
            textFormat: Text.PlainText
            text: "No audio outputs available"
            color: Qt.darker(root.fg, 1.5)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }

        Row {
          width: parent.width
          spacing: Style.space(8)

          Text {
            width: Style.space(34)
            textFormat: Text.PlainText
            text: "󰍹"
            color: root.fg
            font.family: root.fontFamily
            font.pixelSize: Style.font.icon
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignHCenter
          }

          PanelSlider {
            width: parent.width - parent.spacing - Style.space(34)
            anchors.verticalCenter: parent.verticalCenter
            bar: root.bar
            minimum: 0
            maximum: 100
            step: 1
            integer: true
            tickCount: 5
            value: root.brightnessPercent
            onReleased: function(value) { root.setBrightness(value) }
          }
        }
      }

      PanelSeparator { foreground: root.fg }

      Column {
        width: parent.width
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: "Power profile"
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Row {
          id: profileRow
          width: parent.width
          spacing: Style.space(6)

          readonly property real cellWidth: root.profiles.length > 0
            ? (width - spacing * (root.profiles.length - 1)) / root.profiles.length
            : 0

          Repeater {
            model: root.profiles

            Button {
              required property var modelData
              width: profileRow.cellWidth
              iconText: StatusModel.profileIcon(String(modelData))
              iconSize: Style.font.title
              text: StatusModel.profileLabel(String(modelData))
              tooltipText: StatusModel.profileHint(String(modelData))
              fontSize: Style.font.bodySmall
              foreground: root.fg
              fontFamily: root.fontFamily
              horizontalPadding: Style.spacing.controlPaddingX
              verticalPadding: Style.spacing.controlPaddingY + Style.space(2)
              bordered: true
              selected: root.activeProfile === modelData
              onClicked: root.setPowerProfile(modelData)
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: root.profiles.length > 0
          text: "Your choice is saved separately for battery and AC power"
          color: Qt.darker(root.fg, 1.5)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
          width: parent.width
        }
      }
    }
  }

  Component {
    id: wifiPage

    Column {
      width: parent.width
      spacing: Style.space(10)

      Row {
        width: parent.width
        spacing: Style.space(8)

        Text {
          width: parent.width - wifiToggle.width - parent.spacing
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: "Wi-Fi"
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          font.bold: true
        }

        ToggleSwitch {
          id: wifiToggle
          anchors.verticalCenter: parent.verticalCenter
          checked: root.wifiOn
          foreground: root.fg
          onToggled: root.toggleWifi()
        }
      }

      Text {
        textFormat: Text.PlainText
        text: root.wifiOn
          ? "Choose a network to connect:"
          : "Wi-Fi is off. Turn it on to see available networks."
        color: Qt.darker(root.fg, 1.4)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        wrapMode: Text.Wrap
        width: parent.width
      }

      Repeater {
        model: root.wifiRows

        Button {
          required property var modelData
          width: parent.width
          bordered: true
          selected: modelData.connected
          iconText: root.wifiGlyph(modelData.signal) + (modelData.security && !modelData.known ? " 󰌁" : "")
          text: modelData.ssid + (modelData.connected ? "  · connected" : "")
          foreground: root.fg
          fontFamily: root.fontFamily
          onClicked: root.selectWifi(modelData)
        }
      }

      Column {
        visible: root.passwordSsid !== ""
        width: parent.width
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: "Password · " + root.passwordSsid
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        TextField {
          id: wifiPass
          width: parent.width
          password: true
          foreground: root.fg
          placeholderText: "Password"
          text: root.passwordText
          onTextChanged: if (text !== root.passwordText) root.passwordText = text
          Keys.onReturnPressed: root.submitWifiPassword()
        }

        Row {
          spacing: Style.space(8)

          Button {
            text: "Cancel"
            bordered: true
            foreground: root.fg
            fontFamily: root.fontFamily
            onClicked: { root.passwordSsid = ""; root.passwordText = "" }
          }

          Button {
            text: "Connect"
            bordered: true
            selected: true
            foreground: root.fg
            fontFamily: root.fontFamily
            onClicked: root.submitWifiPassword()
          }
        }
      }
    }
  }

  Component {
    id: bluetoothPage

    Column {
      width: parent.width
      spacing: Style.space(10)

      Row {
        width: parent.width
        spacing: Style.space(8)

        Text {
          width: parent.width - btToggle.width - parent.spacing
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: "Bluetooth"
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          font.bold: true
        }

        ToggleSwitch {
          id: btToggle
          anchors.verticalCenter: parent.verticalCenter
          checked: root.bluetoothOn
          foreground: root.fg
          onToggled: root.toggleBluetooth()
        }
      }

      Button {
        visible: root.bluetoothOn
        width: parent.width
        bordered: true
        iconText: "󰌗"
        text: root.adapter && root.adapter.discovering ? "Scanning…" : "Scan for devices"
        foreground: root.fg
        fontFamily: root.fontFamily
        onClicked: {
          if (root.adapter && !root.adapter.discovering) {
            root.adapter.discovering = true
            root.owesBtDiscovery = true
          }
        }
      }

      Text {
        visible: root.btRows.length === 0
        textFormat: Text.PlainText
        text: root.bluetoothOn
          ? "No devices found. Turn a device on and press Scan."
          : "Bluetooth is off. Turn it on to scan for devices."
        color: Qt.darker(root.fg, 1.4)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        wrapMode: Text.Wrap
        width: parent.width
      }

      Repeater {
        model: root.btRows

        Button {
          required property var modelData
          width: parent.width
          bordered: true
          selected: modelData.connected
          iconText: "󰊨"
          text: modelData.name + (modelData.connected
            ? "  · connected"
            : (modelData.known ? "  · saved" : "  · new"))
          foreground: root.fg
          fontFamily: root.fontFamily
          onClicked: root.selectBluetooth(modelData)
        }
      }
    }
  }
}
