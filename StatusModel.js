// Small shared helpers for the control-center panel.
// Glyphs follow the stock Omarchy power/audio panels so the same icon font
// renders them consistently.

function batteryPresent(device) {
  return !!(device && device.isPresent)
}

function batteryFraction(device) {
  return batteryPresent(device) ? Math.max(0, Math.min(1, device.percentage)) : 0
}

function chargeLimitActive(device, onBattery, states) {
  var d = device || {}
  var s = states || {}
  if (!batteryPresent(d) || onBattery) return false

  var fraction = batteryFraction(d)
  if (d.state === s.Discharging) return false
  if (d.state === s.PendingCharge) return true
  if (d.state === s.FullyCharged && fraction < 0.99) return true
  if (d.state !== s.Charging || fraction >= 0.99) return false

  return Number(d.changeRate || 0) <= 0.2 || Number(d.timeToFull || 0) >= 8 * 60 * 60
}

function batteryIcon(device, onBattery, states) {
  if (!batteryPresent(device)) return ""

  var chargingIcons = ["󰢜", "󰂆", "󰂇", "󰂈", "󰢝", "󰂉", "󰢞", "󰂊", "󰂋", "󰂅"]
  var defaultIcons = ["󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹"]
  var s = states || {}
  var index = Math.max(0, Math.min(9, Math.floor(batteryFraction(device) * 10)))

  if (chargeLimitActive(device, onBattery, states)) return defaultIcons[index]
  if (device.state === s.FullyCharged) return "󰂅"
  if (!onBattery) return chargingIcons[index]
  return defaultIcons[index]
}

function batteryStatus(device, onBattery, states) {
  if (!batteryPresent(device)) return "No battery"
  var s = states || {}
  if (chargeLimitActive(device, onBattery, states)) return "Charge limit"
  if (onBattery || device.state === s.Discharging) return "On battery"
  if (device.state === s.FullyCharged || (!onBattery && batteryFraction(device) >= 0.99)) return "Fully charged"
  if (!onBattery) return "Charging"
  return "Battery"
}

function compactDuration(seconds) {
  var value = Number(seconds)
  if (!isFinite(value) || value <= 0) return ""
  var minutes = Math.round(value / 60)
  if (minutes < 1) return ""
  if (minutes < 60) return minutes + "m"
  var hours = Math.floor(minutes / 60)
  var rest = minutes % 60
  return rest ? hours + "h" + rest + "m" : hours + "h"
}

function batteryDetail(device, onBattery, states) {
  var label = batteryStatus(device, onBattery, states)
  if (!batteryPresent(device)) return label

  if (onBattery || device.state === (states || {}).Discharging) {
    var left = compactDuration(device.timeToEmpty)
    return left ? label + " · " + left : label
  }
  if (!onBattery) {
    var full = compactDuration(device.timeToFull)
    return full ? label + " · " + full : label
  }
  return label
}

// ---- Power profiles -------------------------------------------------------
// `omarchy-powerprofiles-list --active-state` answers one profile per line
// as "<name>\t<1|0>", the 1 marking the profile in use.
function parseProfiles(raw) {
  var lines = String(raw || "").split("\n")
  var list = []
  var active = ""
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (!line) continue
    var parts = line.split("\t")
    if (!parts[0]) continue
    list.push(parts[0])
    if (parts[1] === "1") active = parts[0]
  }
  return { profiles: list, activeProfile: active }
}

function profileIcon(name) {
  if (name === "power-saver") return "󰌪"
  if (name === "balanced") return "󰊚"
  if (name === "performance") return "󰓅"
  return "󰂄"
}

function profileLabel(name) {
  if (name === "power-saver") return "Power saver"
  if (name === "balanced") return "Balanced"
  if (name === "performance") return "Performance"
  return String(name || "")
}

function profileHint(name) {
  if (name === "power-saver") return "Reduce power use and extend battery life"
  if (name === "balanced") return "Balance performance and power use"
  if (name === "performance") return "Maximize performance"
  return ""
}

function volumeIcon(volume, muted) {
  if (muted || Number(volume) <= 0) return ""
  var value = Number(volume)
  if (value >= 0.67) return ""
  if (value >= 0.34) return ""
  return ""
}
