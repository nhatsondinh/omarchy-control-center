import QtQuick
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

// One compact phone-style orb: battery % in the centre, four Wi-Fi dots below
// it, and the surrounding ring filled to the current volume level. Everything
// comes from services already loaded by the shell, so it adds no polling.
BarWidget {
  id: root
  moduleName: "io.github.nhatsondinh.control-center"

  readonly property var battery: UPower.displayDevice
  readonly property bool batteryPresent: StatusModel.batteryPresent(battery)
  readonly property var upowerStates: ({
    Charging: UPowerDeviceState.Charging,
    Discharging: UPowerDeviceState.Discharging,
    FullyCharged: UPowerDeviceState.FullyCharged,
    PendingCharge: UPowerDeviceState.PendingCharge
  })
  readonly property int batteryPercent: batteryPresent ? Math.round(StatusModel.batteryFraction(battery) * 100) : 0
  readonly property int lowBatteryThreshold: 20
  readonly property bool lowBattery: batteryPresent && batteryPercent > 0 && batteryPercent <= lowBatteryThreshold
  readonly property bool pluggedIn: batteryPresent && (
    !UPower.onBattery
    || battery.state === UPowerDeviceState.Charging
    || battery.state === UPowerDeviceState.PendingCharge
    || battery.state === UPowerDeviceState.FullyCharged
  )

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

  function findConnectedWifi() {
    var wd = wifiDevice
    var nets = wd && wd.networks ? wd.networks.values : []
    for (var i = 0; i < nets.length; i++) {
      var net = nets[i]
      if (net && net.connected) return net
    }
    return null
  }

  readonly property bool wifiOn: Networking.wifiEnabled
  readonly property var wifiDevice: findWifiDevice()
  readonly property var connectedWifi: findConnectedWifi()
  readonly property int wifiSignal: connectedWifi
    ? Math.round((connectedWifi.signalStrength || 0) * 100)
    : (wifiDevice && wifiDevice.connected ? 50 : 0)
  // 0 = off / no link, 1..4 = weak -> strong Wi-Fi dots.
  readonly property int wifiDots: !wifiOn ? 0
    : (wifiSignal >= 75 ? 4 : wifiSignal >= 50 ? 3 : wifiSignal >= 25 ? 2 : wifiSignal > 0 ? 1 : 0)

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property bool hasAudio: !!(sink && sink.audio)
  readonly property real volume: hasAudio ? sink.audio.volume : 0
  readonly property bool muted: hasAudio ? sink.audio.muted : false

  // ---- Panel lifecycle: same shape the stock Panel widgets use. ------------
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item
    ? panelLoader.item.popoutSwitchClosing === true : false

  function open() { if (panelLoader.item) panelLoader.item.open() }
  function close() { if (panelLoader.item) panelLoader.item.close() }
  function togglePanel() { if (panelLoader.item) panelLoader.item.toggle() }
  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Loader {
    id: panelLoader
    active: true
    visible: false
    source: Qt.resolvedUrl("Panel.qml")
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  ShellIpc {
    target: "io.github.nhatsondinh.control-center"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function showPage(page: string): void {
      if (panelLoader.item) panelLoader.item.page = page
      root.open()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    // Low battery paints the ring, shell and number in the theme's red.
    property color statusColor: root.lowBattery ? Commons.Color.urgent : foreground
    bar: root.bar
    text: ""
    labelVisible: false
    hasVisualContent: true
    keepSpace: true
    fixedWidth: 34
    fixedHeight: button.barSize
    horizontalMargin: 0
    verticalPadding: 0
    centerFigures: false
    tooltipText: root.batteryPresent
      ? StatusModel.batteryDetail(battery, UPower.onBattery, upowerStates) + " · Control Center"
      : "Control Center"

    Canvas {
      id: statusCanvas
      anchors.centerIn: parent
      width: 34
      height: parent.height
      antialiasing: true

      function faded(alpha) {
        var c = button.statusColor
        return Qt.rgba(c.r, c.g, c.b, alpha)
      }

      onPaint: {
        var ctx = getContext("2d")
        var cx = width / 2
        var cy = height / 2
        ctx.clearRect(0, 0, width, height)

        // The rest of the circle is the volume ring: dim base + bright arc.
        var ringR = 10.5
        ctx.lineCap = "round"
        ctx.lineWidth = 2
        ctx.strokeStyle = faded(0.18)
        ctx.beginPath()
        ctx.arc(cx, cy, ringR, 0, Math.PI * 2)
        ctx.stroke()

        var level = root.muted ? 0 : Math.max(0, Math.min(1, root.volume))
        if (level > 0) {
          ctx.strokeStyle = faded(0.95)
          ctx.beginPath()
          ctx.arc(cx, cy, ringR, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * level)
          ctx.stroke()
        }

        // Battery orb; the percentage is drawn by the Text below.
        ctx.beginPath()
        ctx.arc(cx, cy, 8, 0, Math.PI * 2)
        ctx.fillStyle = faded(0.10)
        ctx.fill()
        ctx.lineWidth = 1
        ctx.strokeStyle = faded(0.40)
        ctx.stroke()

        // Four Wi-Fi dots under the percentage.
        for (var i = 0; i < 4; i++) {
          ctx.beginPath()
          ctx.arc(cx + (i - 1.5) * 3.6, cy + 6.5, 1.15, 0, Math.PI * 2)
          ctx.fillStyle = faded(i < root.wifiDots ? 0.95 : 0.22)
          ctx.fill()
        }

        // Small charging bolt at the bottom-right of the orb.
        if (root.pluggedIn) {
          ctx.fillStyle = faded(0.95)
          ctx.beginPath()
          ctx.moveTo(cx + 7.8, cy + 1.2)
          ctx.lineTo(cx + 5.8, cy + 5.4)
          ctx.lineTo(cx + 7.4, cy + 5.4)
          ctx.lineTo(cx + 6.2, cy + 9.4)
          ctx.lineTo(cx + 9.0, cy + 4.4)
          ctx.lineTo(cx + 7.4, cy + 4.4)
          ctx.closePath()
          ctx.fill()
        }
      }

      Connections {
        target: root
        function onBatteryPercentChanged() { statusCanvas.requestPaint() }
        function onLowBatteryChanged() { statusCanvas.requestPaint() }
        function onPluggedInChanged() { statusCanvas.requestPaint() }
        function onWifiOnChanged() { statusCanvas.requestPaint() }
        function onWifiDotsChanged() { statusCanvas.requestPaint() }
        function onVolumeChanged() { statusCanvas.requestPaint() }
        function onMutedChanged() { statusCanvas.requestPaint() }
      }

      Connections {
        target: button
        function onForegroundChanged() { statusCanvas.requestPaint() }
      }

      Component.onCompleted: requestPaint()
    }

    Text {
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.verticalCenter: parent.verticalCenter
      anchors.verticalCenterOffset: -2
      text: root.batteryPresent ? root.batteryPercent : "--"
      textFormat: Text.PlainText
      color: button.statusColor
      font.family: button.fontFamily
      font.pixelSize: 9
      font.bold: true
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
    }

    onPressed: function(b) {
      if (b === Qt.LeftButton) root.togglePanel()
    }
  }
}
