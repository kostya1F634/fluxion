import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// TLP's three power profiles (power-saver, balanced, performance) on the bar,
// with a battery monitor and display settings in the popup. The icon follows
// the active profile; left click opens the popup, right click or the wheel
// steps through the profiles. tlpctl talks to tlp-pd over D-Bus, so switching
// needs neither root nor a terminal.
BarWidget {
  id: root
  moduleName: "kostya.tlp-power"

  // `omarchy agent look plugin` creates the widget with this module name and
  // no bar around it: stay visible there so the strip can be inspected.
  readonly property bool previewMode: moduleName === "preview"
  readonly property var profiles: ["power-saver", "balanced", "performance"]
  readonly property var gpuModes: ["quiet", "balanced", "performance"]

  property string activeProfile: ""
  property bool available: false
  property bool opened: false
  property bool switching: false
  property bool switchFailed: false
  property string pendingProfile: ""
  property bool refreshPending: false
  property string currentTab: "overview"
  // Invalidates a get result that left before a set began, so a slow query
  // cannot paint the old profile over a switch that already succeeded.
  property int queryToken: 0

  // CPU/GPU telemetry and capability flags from scripts/stats.sh.
  property var statsInfo: ({})
  property bool gpuSwitching: false
  property bool gpuSwitchFailed: false
  property string pendingGpuMode: ""
  property bool boostBusy: false
  property bool boostFailed: false
  property bool boostPending: false
  property bool limitBusy: false
  property bool limitFailed: false

  // Bar display options, stored in this widget's shell.json entry. The local
  // object keeps two quick toggles from racing on a stale `settings` echo:
  // every write carries both booleans.
  property var displayOptions: ({
    showPercentage: setting("showPercentage", false) === true,
    showWatts: setting("showWatts", false) === true,
    sensorInterval: root.normalizeSensorInterval(setting("sensorInterval", 2)),
    barOrder: root.normalizeBarOrder(setting("barOrder", ["watts", "icon", "percentage"]))
  })
  readonly property bool showPercentage: root.displayOptions.showPercentage === true
  readonly property bool showWatts: root.displayOptions.showWatts === true
  readonly property real sensorInterval: root.normalizeSensorInterval(root.displayOptions.sensorInterval)
  readonly property var barOrder: root.normalizeBarOrder(root.displayOptions.barOrder)
  readonly property var sensorIntervalValues: [0.1, 0.2, 0.5, 1, 2, 5, 10]
  readonly property real barSpacing: Style.space(4)
  readonly property real barWattsWidth: wattsMetrics.advanceWidth
  readonly property real barPercentWidth: percentMetrics.advanceWidth
  readonly property real barContentWidth: {
    var total = 0
    var count = 0
    for (var i = 0; i < root.barOrder.length; i++) {
      var element = root.barOrder[i]
      if (!root.barElementVisible(element)) continue
      total += root.barElementWidth(element)
      count++
    }
    return total + (count > 1 ? root.barSpacing * (count - 1) : 0)
  }

  readonly property string shownProfile: activeProfile !== "" ? activeProfile : "balanced"
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string currentLabel: root.profileLabel(root.shownProfile)
  readonly property string tooltipText: root.available
    ? strings.t("tlp.tooltip").arg(root.currentLabel)
    : strings.t("tlp.unavailable")

  readonly property bool batteryPresent: {
    var device = UPower.displayDevice
    return !!(device && device.isPresent)
  }
  readonly property real batteryFraction: {
    var device = UPower.displayDevice
    return root.batteryPresent ? Math.max(0, Math.min(1, device.percentage)) : 0
  }
  // Charging, full, and a charge threshold read as the theme's positive accent.
  // On battery the level takes over: the theme's warning through amber to
  // urgent, so a dropping battery changes colour before it changes text.
  readonly property color batteryColor: {
    var device = UPower.displayDevice
    if (!(device && device.isPresent)) return root.foreground
    if (device.state === UPowerDeviceState.Charging
        || device.state === UPowerDeviceState.FullyCharged
        || device.state === UPowerDeviceState.PendingCharge) return Commons.Color.accent
    var percent = root.batteryFraction * 100
    if (percent <= 10) return Commons.Color.urgent
    if (percent <= 20) return Util.mix(Commons.Color.warning, Commons.Color.urgent, 0.55)
    if (percent <= 40) return Commons.Color.warning
    return root.foreground
  }
  readonly property string batteryPercentText: root.batteryPresent
    ? Commons.I18n.formatNumber(Math.round(root.batteryFraction * 100)) + "%"
    : ""
  // `omarchy-battery-status --shell` feeds the Overview while it is open: it
  // has the battery's full capacity (size), health, and a time estimate built
  // from the actual remaining energy and instantaneous draw, so a worn battery
  // is counted at what it really holds. The bar labels keep using UPower's
  // reactive values, which need no polling.
  property var batteryInfo: ({})
  property var batteryRateInfo: ({})
  readonly property string batterySizeText: root.batteryInfo.size
    ? String(root.batteryInfo.size).replace(/([0-9])Wh$/, "$1 Wh")
    : ""
  readonly property string batteryHealthText: root.batteryInfo.health
    ? String(root.batteryInfo.health)
    : ""
  readonly property string batteryTimeText: {
    var state = String(root.batteryInfo.state || "")
    if (state === "holding" || state === "fully-charged" || state === "empty") return ""
    if (root.overviewPowerText === "0 W") return ""
    return String(root.batteryInfo.time || "")
  }
  readonly property string batteryTimeLabel: root.batteryInfo.state === "charging"
    ? strings.t("tlp.overview.timeToFull")
    : strings.t("tlp.overview.timeLeft")
  readonly property bool batteryLimitSupported: String(root.batteryInfo.limit_supported || "") === "1"
  readonly property bool batteryLimitOn: {
    var state = String(root.batteryInfo.limit_state || "")
    return state === "on" || state === "once"
  }
  readonly property string batteryLimitThreshold: {
    var threshold = String(root.batteryInfo.threshold || "")
    if (threshold !== "") return threshold
    var end = String(root.batteryInfo.limit_end || "")
    return end !== "" ? end + "%" : "—"
  }
  readonly property string overviewPercentText: root.batteryPercentText !== ""
    ? root.batteryPercentText
    : String(root.batteryInfo.percentage || "")
  readonly property string overviewPowerText: {
    var raw = String(root.batteryInfo.rate || "")
    if (raw === "") return root.powerText
    var watts = Math.abs(parseFloat(raw))
    var state = String(root.batteryInfo.state || "")
    var atLimit = state === "holding" || state === "fully-charged" || state === "empty"
    if (atLimit || !isFinite(watts) || watts < 0.05) return "0 W"
    var direction = state === "charging"
      ? "charging"
      : (state === "discharging" || UPower.onBattery ? "discharging" : "")
    return root.formatSignedPower(watts, direction)
  }
  // The battery's flow in watts: consumption on battery, charge input on AC.
  // A full battery or a charge threshold (80%, 100%, as configured) means no
  // flow, even if UPower reports a trickle, so that reads as 0 W.
  readonly property real batterySysfsWatts: {
    var rate = Number(root.batteryRateInfo.battery_rate_w)
    return isFinite(rate) && root.batteryRateInfo.battery_rate_w !== undefined ? rate : -1
  }
  readonly property string powerText: {
    var device = UPower.displayDevice
    if (!(device && device.isPresent)) return ""
    var watts = root.batterySysfsWatts >= 0
      ? root.batterySysfsWatts
      : Math.abs(Number(device.changeRate) || 0)
    var sysfsStatus = String(root.batteryRateInfo.battery_status || "")
    var atLimit
    if (sysfsStatus !== "") {
      // The sysfs status changes at the charge threshold before UPower's state
      // catches up, so it decides whether anything is flowing.
      atLimit = sysfsStatus !== "Charging" && sysfsStatus !== "Discharging"
    } else {
      atLimit = device.state === UPowerDeviceState.FullyCharged
        || device.state === UPowerDeviceState.PendingCharge
        || device.state === UPowerDeviceState.Empty
        || (!UPower.onBattery && root.batteryFraction >= 0.995)
    }
    if (atLimit || !isFinite(watts) || watts < 0.05) return "0 W"
    var direction = ""
    if (sysfsStatus !== "") direction = sysfsStatus.toLowerCase()
    else if (device.state === UPowerDeviceState.Charging) direction = "charging"
    else if (device.state === UPowerDeviceState.Discharging || UPower.onBattery) direction = "discharging"
    return root.formatSignedPower(watts, direction)
  }
  readonly property var chargingIcons: ["󰢜", "󰂆", "󰂇", "󰂈", "󰢝", "󰂉", "󰢞", "󰂊", "󰂋", "󰂅"]
  readonly property var batteryIcons: ["󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹"]

  // ---- CPU / GPU telemetry and capability checks ----
  readonly property string cpuVendor: String(root.statsInfo.cpu_vendor || "")
  readonly property string gpuMode: String(root.statsInfo.platform_profile || "")
  readonly property string gpuModeChoices: String(root.statsInfo.platform_choices || "")
  readonly property bool asusctlAvailable: String(root.statsInfo.asusctl_available || "") === "1"
  // GPU power modes need an AMD platform, asusctl, and all three choices.
  readonly property bool gpuModesAvailable: {
    if (root.cpuVendor !== "AuthenticAMD" || !root.asusctlAvailable) return false
    if (root.gpuMode === "") return false
    var choices = root.gpuModeChoices.trim().split(/\s+/)
    return choices.indexOf("quiet") !== -1
      && choices.indexOf("balanced") !== -1
      && choices.indexOf("performance") !== -1
  }
  readonly property string boostBackend: String(root.statsInfo.boost_backend || "")
  readonly property bool boostAvailable: root.boostBackend === "intel" || root.boostBackend === "cpufreq"
  readonly property bool boostEnabled: String(root.statsInfo.boost_enabled || "") === "1"
  readonly property string cpuTempText: root.formatTemperature(root.statsInfo.cpu_temp_mc)
  readonly property string cpuFreqText: root.formatCpuFrequency(root.statsInfo.cpu_freq_khz)
  readonly property string gpuTempText: root.formatTemperature(root.statsInfo.gpu_temp_mc)
  readonly property string gpuFreqText: root.formatGpuFrequency(root.statsInfo.gpu_freq_hz)
  readonly property bool hibernateState: String(root.statsInfo.hibernate_state || "") === "1"
  readonly property bool hibernateSwap: String(root.statsInfo.hibernate_swap_ok || "") === "1"
  readonly property bool hibernateResume: String(root.statsInfo.hibernate_resume || "") === "1"
  readonly property bool hibernateInitramfs: String(root.statsInfo.hibernate_initramfs || "") === "1"
  readonly property bool hibernateService: String(root.statsInfo.hibernate_service || "") === "1"
  readonly property bool hibernationReady: root.hibernateState && root.hibernateSwap
    && root.hibernateResume && root.hibernateInitramfs && root.hibernateService
  readonly property string swapText: {
    var swap = Number(root.statsInfo.swap_total_kb)
    var mem = Number(root.statsInfo.mem_total_kb)
    if (!isFinite(swap) || swap <= 0) return "—"
    var swapGib = Commons.I18n.formatNumber(swap / 1048576, 1)
    if (!isFinite(mem) || mem <= 0) return swapGib + " GiB"
    return swapGib + " / " + Commons.I18n.formatNumber(mem / 1048576, 1) + " GiB"
  }
  readonly property string statsScript: {
    var url = String(Qt.resolvedUrl("scripts/stats.sh"))
    if (url.indexOf("file://") === 0) url = url.substring(7)
    try { return decodeURIComponent(url) } catch (e) { return url }
  }
  readonly property string batteryRateScript: {
    var url = String(Qt.resolvedUrl("scripts/battery-rate.sh"))
    if (url.indexOf("file://") === 0) url = url.substring(7)
    try { return decodeURIComponent(url) } catch (e) { return url }
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function profileIcon(name) {
    switch (name) {
      case "power-saver": return "󰌪"
      case "performance": return "󰓅"
      default: return "󰊚"
    }
  }

  function profileLabel(name) {
    switch (name) {
      case "power-saver": return strings.t("tlp.profile.powerSaver")
      case "performance": return strings.t("tlp.profile.performance")
      default: return strings.t("tlp.profile.balanced")
    }
  }

  function profileShortLabel(name) {
    switch (name) {
      case "power-saver": return strings.t("tlp.profile.short.powerSaver")
      case "performance": return strings.t("tlp.profile.short.performance")
      default: return strings.t("tlp.profile.short.balanced")
    }
  }

  function profileName(profile) {
    switch (profile) {
      case PowerProfile.PowerSaver: return "power-saver"
      case PowerProfile.Performance: return "performance"
      case PowerProfile.Balanced: return "balanced"
      default: return ""
    }
  }

  function batteryIcon() {
    var device = UPower.displayDevice
    if (!(device && device.isPresent)) return "󰂄"
    if (device.state === UPowerDeviceState.FullyCharged) return "󰂅"
    var index = Math.max(0, Math.min(9, Math.floor(root.batteryFraction * 10)))
    var charging = device.state === UPowerDeviceState.Charging || device.state === UPowerDeviceState.PendingCharge
    return (charging ? root.chargingIcons : root.batteryIcons)[index]
  }

  function batteryStateLabel() {
    var device = UPower.displayDevice
    if (!(device && device.isPresent)) return strings.t("tlp.overview.noBattery")
    switch (device.state) {
      case UPowerDeviceState.Charging: return strings.t("tlp.state.charging")
      case UPowerDeviceState.Discharging: return strings.t("tlp.state.discharging")
      case UPowerDeviceState.FullyCharged: return strings.t("tlp.state.full")
      case UPowerDeviceState.PendingCharge: return strings.t("tlp.state.pending")
      case UPowerDeviceState.Empty: return strings.t("tlp.state.empty")
    }
    return UPower.onBattery ? strings.t("tlp.state.discharging") : strings.t("tlp.state.ac")
  }

  function refreshBatteryInfo() {
    if (batteryProc.running) return
    batteryProc.running = true
  }

  function parseTabbed(raw) {
    var text = String(raw || "")
    if (text.length > 8192) text = text.substring(0, 8192)
    var next = {}
    var lines = text.split("\n")
    for (var i = 0; i < lines.length; i++) {
      var at = lines[i].indexOf("\t")
      if (at <= 0) continue
      var key = lines[i].substring(0, at)
      var value = lines[i].substring(at + 1).trim()
      if (key.length === 0 || key.length > 64 || value.length > 512) continue
      next[key] = value
    }
    return next
  }

  function applyBatteryInfo(raw) {
    var next = root.parseTabbed(raw)
    if (Object.keys(next).length > 0) root.batteryInfo = next
  }

  function refreshBatteryRate() {
    if (batteryRateProc.running) return
    batteryRateProc.running = true
  }

  function applyBatteryRate(raw) {
    var next = root.parseTabbed(raw)
    if (Object.keys(next).length > 0) root.batteryRateInfo = next
  }

  function refreshStats() {
    if (statsProc.running) return
    statsProc.running = true
  }

  function applyStats(raw) {
    var next = root.parseTabbed(raw)
    if (Object.keys(next).length > 0) root.statsInfo = next
  }

  function formatTemperature(milliC) {
    var value = Number(milliC)
    if (!isFinite(value) || value <= 0) return "—"
    return Commons.I18n.formatNumber(Math.round(value / 1000)) + " °C"
  }

  function formatCpuFrequency(khz) {
    var value = Number(khz)
    if (!isFinite(value) || value <= 0) return "—"
    return Commons.I18n.formatNumber(value / 1000000, 2) + " GHz"
  }

  function formatGpuFrequency(hz) {
    var value = Number(hz)
    if (!isFinite(value) || value <= 0) return "—"
    return Commons.I18n.formatNumber(value / 1000000000, 2) + " GHz"
  }

  function formatSignedPower(watts, direction) {
    var value = Commons.I18n.formatNumber(watts, 1) + " W"
    if (direction === "charging") return "+" + value
    if (direction === "discharging") return "−" + value
    return value
  }

  function normalizeBarOrder(value) {
    var known = ["watts", "icon", "percentage"]
    var source = Array.isArray(value) ? value : (typeof value === "string" ? value.split(",") : [])
    var order = []
    for (var i = 0; i < source.length; i++) {
      var element = String(source[i]).trim()
      if (known.indexOf(element) !== -1 && order.indexOf(element) === -1) order.push(element)
    }
    for (var j = 0; j < known.length; j++) {
      if (order.indexOf(known[j]) === -1) order.push(known[j])
    }
    return order
  }

  function barElementLabel(element) {
    switch (element) {
      case "watts": return strings.t("tlp.settings.orderWatts")
      case "percentage": return strings.t("tlp.settings.orderCharge")
      default: return strings.t("tlp.settings.orderIcon")
    }
  }

  function barElementVisible(element) {
    if (element === "watts") return root.showWatts && !root.vertical && root.powerText !== ""
    if (element === "percentage") return root.showPercentage && !root.vertical && root.batteryPercentText !== ""
    return true
  }

  function barElementWidth(element) {
    if (!root.barElementVisible(element)) return 0
    if (element === "watts") return root.barWattsWidth
    if (element === "percentage") return root.barPercentWidth
    return root.vertical ? root.barSize : Style.bar.iconSlot
  }

  function setBarOrder(value) {
    var next = {
      showPercentage: root.showPercentage,
      showWatts: root.showWatts,
      sensorInterval: root.sensorInterval,
      barOrder: root.normalizeBarOrder(value)
    }
    root.displayOptions = next
    root.persistSettings(next)
  }

  function moveBarElement(index, delta) {
    if (index < 0 || index >= root.barOrder.length) return
    var target = index + delta
    if (target < 0 || target >= root.barOrder.length) return
    var nextOrder = root.barOrder.slice()
    var moved = nextOrder[index]
    nextOrder[index] = nextOrder[target]
    nextOrder[target] = moved
    root.setBarOrder(nextOrder)
  }

  function gpuModeLabel(mode) {
    switch (mode) {
      case "quiet": return strings.t("gpu.quiet")
      case "performance": return strings.t("gpu.performance")
      default: return strings.t("gpu.balanced")
    }
  }

  function gpuModeIcon(mode) {
    switch (mode) {
      case "quiet": return "󰌪"
      case "performance": return "󰓅"
      default: return "󰊚"
    }
  }

  function gpuModeName(mode) {
    switch (mode) {
      case "quiet": return "Quiet"
      case "performance": return "Performance"
      default: return "Balanced"
    }
  }

  function setGpuMode(mode) {
    if (!root.gpuModesAvailable || root.gpuSwitching) return
    if (root.gpuModes.indexOf(String(mode)) === -1) return
    root.gpuSwitchFailed = false
    root.gpuSwitching = true
    root.pendingGpuMode = mode
    gpuActionProc.command = ["asusctl", "profile", "set", root.gpuModeName(mode)]
    gpuActionProc.running = true
  }

  function boostCommand(enabled) {
    var path = ""
    var value = ""
    if (root.boostBackend === "intel") {
      path = "/sys/devices/system/cpu/intel_pstate/no_turbo"
      value = enabled ? "0" : "1"
    } else if (root.boostBackend === "cpufreq") {
      path = "/sys/devices/system/cpu/cpufreq/boost"
      value = enabled ? "1" : "0"
    } else {
      return []
    }
    return ["pkexec", "/usr/bin/bash", "-c", "printf " + value + " > " + path]
  }

  function toggleBoost() {
    if (!root.boostAvailable || root.boostBusy) return
    root.boostFailed = false
    root.boostBusy = true
    root.boostPending = !root.boostEnabled
    boostActionProc.command = root.boostCommand(root.boostPending)
    boostActionProc.running = true
  }

  function toggleBatteryLimit() {
    if (!root.batteryLimitSupported || root.limitBusy) return
    root.limitFailed = false
    root.limitBusy = true
    limitActionProc.command = ["omarchy-battery-limit", root.batteryLimitOn ? "off" : "on"]
    limitActionProc.running = true
  }

  function syncFromService() {
    var name = root.profileName(PowerProfiles.profile)
    if (name !== "") root.activeProfile = name
  }

  function normalizeSensorInterval(value) {
    var choices = [0.1, 0.2, 0.5, 1, 2, 5, 10]
    var seconds = Number(value)
    for (var i = 0; i < choices.length; i++)
      if (Math.abs(seconds - choices[i]) < 0.001) return choices[i]
    return 2
  }

  function persistSettings(next) {
    var entry = { id: root.moduleName }
    for (var key in root.settings) {
      if (key !== "id") entry[key] = root.settings[key]
    }
    entry.showPercentage = next.showPercentage
    entry.showWatts = next.showWatts
    entry.sensorInterval = next.sensorInterval
    entry.barOrder = next.barOrder
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  // Persist a display option in shell.json and apply it here at once, as the
  // clock's format switch does. All values go into every write so a second
  // change moments later cannot drop the first one.
  function toggleSetting(name) {
    if (name !== "showPercentage" && name !== "showWatts") return
    var next = {
      showPercentage: root.showPercentage,
      showWatts: root.showWatts,
      sensorInterval: root.sensorInterval,
      barOrder: root.barOrder
    }
    next[name] = !next[name]
    root.displayOptions = next
    root.persistSettings(next)
  }

  function setSensorInterval(value) {
    var next = {
      showPercentage: root.showPercentage,
      showWatts: root.showWatts,
      sensorInterval: root.normalizeSensorInterval(value),
      barOrder: root.barOrder
    }
    root.displayOptions = next
    root.persistSettings(next)
  }

  function openTab(tab) {
    root.currentTab = tab
    root.opened = true
    root.switchFailed = false
    root.refreshProfile()
    root.refreshStats()
  }

  function open() {
    root.openTab("overview")
  }

  function close() {
    root.opened = false
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  // Ask tlp-pd for the active profile. Skipped while a query is in flight;
  // the set path bumps queryToken so a stale answer is discarded.
  function refreshProfile() {
    if (queryProc.running) {
      root.refreshPending = true
      return
    }
    root.refreshPending = false
    root.queryToken += 1
    queryProc.token = root.queryToken
    queryProc.running = true
  }

  function applyProfile(raw, token) {
    if (token !== root.queryToken) return
    var name = String(raw || "").trim()
    if (root.profiles.indexOf(name) === -1) {
      root.profileQueryFailed()
      return
    }
    root.activeProfile = name
    root.available = true
  }

  function profileQueryFailed() {
    if (root.switching) return
    root.available = false
  }

  function setProfile(name) {
    if (root.profiles.indexOf(String(name)) === -1) return
    if (root.switching || !root.available) return
    if (name === root.activeProfile) {
      root.close()
      return
    }

    root.switchFailed = false
    root.switching = true
    root.pendingProfile = name
    root.queryToken += 1
    actionProc.command = ["tlpctl", "set", name]
    actionProc.running = true
  }

  function cycleStep(delta) {
    if (!root.available) return
    if (root.switching || delta === 0) return
    var count = root.profiles.length
    var index = root.profiles.indexOf(root.activeProfile)
    if (index === -1) index = 1
    var next = root.profiles[((index + delta) % count + count) % count]
    root.setProfile(next)
  }

  function notifyFailure() {
    Quickshell.execDetached([
      "omarchy-notification-send",
      "--app-name", "TLP Power Mode",
      "-u", "normal",
      "-g", "󰅚",
      strings.t("tlp.title"),
      strings.t("tlp.switchFailed")
    ])
  }

  Component.onCompleted: {
    if (root.previewMode) root.available = true
    root.syncFromService()
    root.refreshProfile()
    root.refreshStats()
  }

  Connections {
    target: PowerProfiles
    function onProfileChanged() {
      root.syncFromService()
      if (!root.available) root.refreshProfile()
    }
  }

  visible: true
  implicitWidth: root.barContentWidth
  implicitHeight: root.barSize

  Accessible.role: Accessible.Button
  Accessible.name: root.tooltipText
  Accessible.onPressAction: root.toggle()

  Row {
    id: barRow
    anchors.centerIn: parent
    width: root.barContentWidth
    height: root.barSize
    spacing: root.barSpacing

    Repeater {
      model: root.barOrder

      delegate: Loader {
        required property string modelData

        width: root.barElementWidth(modelData)
        height: root.barSize
        visible: root.barElementVisible(modelData)
        sourceComponent: modelData === "watts" ? wattsPart
          : modelData === "percentage" ? percentPart
          : iconPart
      }
    }
  }

  TextMetrics {
    id: wattsMetrics
    font.family: root.fontFamily
    font.pixelSize: Style.bar.iconFont
    text: root.showWatts && !root.vertical ? root.powerText : ""
  }

  TextMetrics {
    id: percentMetrics
    font.family: root.fontFamily
    font.pixelSize: Style.bar.iconFont
    text: root.showPercentage && !root.vertical ? root.batteryPercentText : ""
  }

  Component {
    id: wattsPart

    BarText {
      text: root.showWatts && !root.vertical ? root.powerText : ""
      foreground: root.batteryColor
      fontFamily: root.fontFamily
    }
  }

  Component {
    id: percentPart

    BarText {
      text: root.showPercentage && !root.vertical ? root.batteryPercentText : ""
      foreground: root.batteryColor
      fontFamily: root.fontFamily
    }
  }

  Component {
    id: iconPart

    BarIconButton {
      bar: root.bar
      text: root.profileIcon(root.shownProfile)
      labelText: ""
      foreground: root.batteryColor
      tooltipText: root.tooltipText
      onPressed: function(mouseButton) {
        if (mouseButton === Qt.RightButton) root.cycleStep(1)
        else root.toggle()
      }
      onWheelMoved: function(delta) {
        if (delta !== 0) root.cycleStep(delta > 0 ? 1 : -1)
      }
    }
  }

  ShellIpc {
    target: "kostya.tlp-power"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function cycle(): void { root.cycleStep(1) }
    function refresh(): void { root.broadcast("refreshProfile") }
    function showOverview(): void { root.openTab("overview") }
    function showGpu(): void { root.openTab("gpu") }
    function showCpu(): void { root.openTab("cpu") }
    function showAdvanced(): void { root.openTab("advanced") }
    function showDiag(): void { root.openTab("diagnostics") }
    function showSettings(): void { root.openTab("settings") }
    function togglePercentage(): void { root.toggleSetting("showPercentage") }
    function toggleWatts(): void { root.toggleSetting("showWatts") }
    function sensorInterval(seconds: string): void { root.setSensorInterval(seconds) }
    function setBarOrder(order: string): void { root.setBarOrder(order) }
    function gpuQuiet(): void { root.setGpuMode("quiet") }
    function gpuBalanced(): void { root.setGpuMode("balanced") }
    function gpuPerformance(): void { root.setGpuMode("performance") }
    function toggleBoost(): void { root.toggleBoost() }
    function toggleChargeLimit(): void { root.toggleBatteryLimit() }
  }

  Process {
    id: queryProc
    property int token: 0
    command: ["tlpctl", "get"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyProfile(text, queryProc.token)
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && queryProc.token === root.queryToken) root.profileQueryFailed()
      if (root.refreshPending) {
        root.refreshPending = false
        Qt.callLater(root.refreshProfile)
      }
    }
  }

  Process {
    id: actionProc
    onExited: function(exitCode) {
      var target = root.pendingProfile
      root.pendingProfile = ""
      root.switching = false
      if (exitCode === 0) {
        if (target !== "") root.activeProfile = target
        root.available = true
        root.switchFailed = false
        root.close()
      } else {
        root.switchFailed = true
        root.notifyFailure()
        root.refreshProfile()
      }
    }
  }

  Process {
    id: batteryProc
    command: ["omarchy-battery-status", "--shell"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyBatteryInfo(text)
    }
  }

  // Only polls while the Overview or Advanced is on screen; the other tabs and
  // a closed popup leave it idle.
  Timer {
    id: batteryTimer
    interval: root.sensorInterval * 1000
    repeat: true
    triggeredOnStart: true
    running: root.opened && (root.currentTab === "overview" || root.currentTab === "advanced")
    onTriggered: root.refreshBatteryInfo()
  }

  Process {
    id: batteryRateProc
    command: ["bash", root.batteryRateScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyBatteryRate(text)
    }
  }

  // Keeps the bar's watt label on the instantaneous sysfs rate. It runs only
  // while the label is shown or the popup is open.
  Timer {
    id: batteryRateTimer
    interval: root.sensorInterval * 1000
    repeat: true
    triggeredOnStart: true
    running: root.showWatts || root.opened
    onTriggered: root.refreshBatteryRate()
  }

  Process {
    id: statsProc
    command: ["bash", root.statsScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStats(text)
    }
  }

  // Feeds the GPU/CPU tabs and the duplicated controls in Overview while the
  // popup is open; the capability check is the one startup call above.
  Timer {
    id: statsTimer
    interval: root.sensorInterval * 1000
    repeat: true
    triggeredOnStart: true
    running: root.opened
    onTriggered: root.refreshStats()
  }

  Process {
    id: gpuActionProc
    onExited: function(exitCode) {
      var target = root.pendingGpuMode
      root.pendingGpuMode = ""
      root.gpuSwitching = false
      if (exitCode === 0) {
        var next = Object.assign({}, root.statsInfo)
        next.platform_profile = target
        root.statsInfo = next
        root.gpuSwitchFailed = false
      } else {
        root.gpuSwitchFailed = true
      }
      root.refreshStats()
    }
  }

  Process {
    id: boostActionProc
    onExited: function(exitCode) {
      root.boostBusy = false
      if (exitCode === 0) {
        var next = Object.assign({}, root.statsInfo)
        next.boost_enabled = root.boostPending ? "1" : "0"
        root.statsInfo = next
        root.boostFailed = false
      } else {
        root.boostFailed = true
      }
      root.refreshStats()
    }
  }

  Process {
    id: limitActionProc
    onExited: function(exitCode) {
      root.limitBusy = false
      if (exitCode !== 0) root.limitFailed = true
      root.refreshBatteryInfo()
    }
  }

  PopupCard {
    id: card
    anchorItem: barRow
    bar: root.bar
    owner: root
    open: root.opened
    contentWidth: card.fittedContentWidth(Style.space(420))
    contentHeight: card.fittedContentHeight(contentColumn.implicitHeight)

    Column {
      id: contentColumn
      width: parent.width
      spacing: Style.space(10)

      ButtonGroup {
        id: tabs
        options: [
          { value: "overview", label: strings.t("tlp.tab.overview") },
          { value: "gpu", label: strings.t("tlp.tab.gpu") },
          { value: "cpu", label: strings.t("tlp.tab.cpu") },
          { value: "advanced", label: strings.t("tlp.tab.advanced") },
          { value: "diagnostics", label: strings.t("tlp.tab.diag") },
          { value: "settings", label: strings.t("tlp.tab.settings") }
        ]
        value: root.currentTab
        foreground: root.foreground
        background: "transparent"
        fontFamily: root.fontFamily
        fontSize: Style.font.bodySmall
        onChanged: function(value) { root.currentTab = value }
      }

      // ---------- Overview: profiles at the top, battery below ----------
      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.currentTab === "overview"

        Column {
          width: parent.width
          spacing: Style.space(2)

          Row {
            id: profileRow
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: root.profiles

              ProfileChoice {
                required property string modelData
                width: (profileRow.width - profileRow.spacing * (root.profiles.length - 1)) / root.profiles.length
                label: root.profileShortLabel(modelData)
                iconText: root.profileIcon(modelData)
                selected: root.activeProfile === modelData
                foreground: root.foreground
                fontFamily: root.fontFamily
                enabled: root.available && !root.switching
                onClicked: root.setProfile(modelData)
              }
            }
          }
        }

        Text {
          width: parent.width
          visible: root.switching
          textFormat: Text.PlainText
          text: strings.t("tlp.switching")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        Text {
          width: parent.width
          visible: !root.available
          textFormat: Text.PlainText
          text: strings.t("tlp.unavailable")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: root.switchFailed
          textFormat: Text.PlainText
          text: strings.t("tlp.switchFailed")
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        // GPU mode and turbo boost are repeated here under the TLP controls.
        PanelSectionHeader {
          text: strings.t("gpu.modeTitle")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Row {
          id: gpuRow
          width: parent.width
          spacing: Style.space(6)

          Repeater {
            model: root.gpuModes

            ProfileChoice {
              required property string modelData
              width: (gpuRow.width - gpuRow.spacing * (root.gpuModes.length - 1)) / root.gpuModes.length
              label: root.gpuModeLabel(modelData)
              iconText: root.gpuModeIcon(modelData)
              selected: root.gpuMode === modelData
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: root.gpuModesAvailable && !root.gpuSwitching
              onClicked: root.setGpuMode(modelData)
            }
          }
        }

        Text {
          width: parent.width
          visible: root.gpuSwitchFailed
          textFormat: Text.PlainText
          text: strings.t("gpu.modeFailed")
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: !root.gpuModesAvailable
          textFormat: Text.PlainText
          text: strings.t("gpu.modeUnavailable")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Toggle {
          width: parent.width
          label: strings.t("cpu.turbo")
          checked: root.boostEnabled
          enabled: root.boostAvailable && !root.boostBusy
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleBoost()
        }

        Text {
          width: parent.width
          visible: root.boostFailed
          textFormat: Text.PlainText
          text: strings.t("cpu.turboFailed")
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: !root.boostAvailable
          textFormat: Text.PlainText
          text: strings.t("cpu.turboUnavailable")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelHero {
          width: parent.width
          title: strings.t("tlp.overview.title")
          meta: root.batteryStateLabel()
          foreground: root.batteryColor
          fontFamily: root.fontFamily

          iconComponent: Component {
            Text {
              textFormat: Text.PlainText
              text: root.batteryIcon()
              color: root.batteryColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
            }
          }
        }

        Rectangle {
          width: parent.width
          height: Style.space(6)
          radius: height / 2
          visible: root.batteryPresent
          color: Style.normalFillFor(root.foreground, Commons.Color.accent)

          Rectangle {
            width: parent.width * root.batteryFraction
            height: parent.height
            radius: parent.radius
            color: root.batteryColor
            Behavior on width {
              NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
            }
            Behavior on color {
              ColorAnimation { duration: Style.duration(160) }
            }
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(4)
          visible: root.batteryPresent

          StatRow {
            label: strings.t("tlp.overview.charge")
            value: root.overviewPercentText
            foreground: root.foreground
            valueColor: root.batteryColor
            fontFamily: root.fontFamily
          }
          StatRow {
            label: strings.t("tlp.overview.power")
            value: root.overviewPowerText !== "" ? root.overviewPowerText : "—"
            foreground: root.foreground
            valueColor: root.batteryColor
            fontFamily: root.fontFamily
          }
          StatRow {
            visible: root.batterySizeText !== ""
            label: strings.t("tlp.overview.size")
            value: root.batterySizeText
            foreground: root.foreground
            fontFamily: root.fontFamily
          }
          StatRow {
            visible: root.batteryHealthText !== ""
            label: strings.t("tlp.overview.health")
            value: root.batteryHealthText
            foreground: root.foreground
            fontFamily: root.fontFamily
          }
          StatRow {
            visible: root.batteryTimeText !== ""
            label: root.batteryTimeLabel
            value: root.batteryTimeText
            foreground: root.foreground
            fontFamily: root.fontFamily
          }
        }

        Text {
          width: parent.width
          visible: root.batteryPresent && root.batteryTimeText !== ""
          textFormat: Text.PlainText
          text: strings.t("tlp.overview.timeHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: !root.batteryPresent
          textFormat: Text.PlainText
          text: strings.t("tlp.overview.noBattery")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
        }
      }

      // ---------- GPU ----------
      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.currentTab === "gpu"

        PanelSectionHeader {
          text: strings.t("gpu.modeTitle")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Row {
          id: gpuTabRow
          width: parent.width
          spacing: Style.space(6)

          Repeater {
            model: root.gpuModes

            ProfileChoice {
              required property string modelData
              width: (gpuTabRow.width - gpuTabRow.spacing * (root.gpuModes.length - 1)) / root.gpuModes.length
              label: root.gpuModeLabel(modelData)
              iconText: root.gpuModeIcon(modelData)
              selected: root.gpuMode === modelData
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: root.gpuModesAvailable && !root.gpuSwitching
              onClicked: root.setGpuMode(modelData)
            }
          }
        }

        Text {
          width: parent.width
          visible: root.gpuSwitchFailed
          textFormat: Text.PlainText
          text: strings.t("gpu.modeFailed")
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: !root.gpuModesAvailable
          textFormat: Text.PlainText
          text: strings.t("gpu.modeUnavailable")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("stats.sensors")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        StatRow {
          label: strings.t("gpu.temp")
          value: root.gpuTempText
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("gpu.freq")
          value: root.gpuFreqText
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
      }

      // ---------- CPU ----------
      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.currentTab === "cpu"

        Toggle {
          width: parent.width
          label: strings.t("cpu.turbo")
          description: strings.t("cpu.turboHint")
          checked: root.boostEnabled
          enabled: root.boostAvailable && !root.boostBusy
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleBoost()
        }

        Text {
          width: parent.width
          visible: root.boostAvailable
          textFormat: Text.PlainText
          text: strings.t("cpu.turboAuthHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: root.boostFailed
          textFormat: Text.PlainText
          text: strings.t("cpu.turboFailed")
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: !root.boostAvailable
          textFormat: Text.PlainText
          text: strings.t("cpu.turboUnavailable")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("stats.sensors")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        StatRow {
          label: strings.t("cpu.temp")
          value: root.cpuTempText
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("cpu.freq")
          value: root.cpuFreqText
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
      }

      // ---------- Advanced: battery protection and platform summary ----------
      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.currentTab === "advanced"

        PanelSectionHeader {
          text: strings.t("advanced.batteryTitle")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Toggle {
          width: parent.width
          label: strings.t("advanced.chargeLimit")
          description: strings.t("advanced.chargeLimitHint")
          checked: root.batteryLimitOn
          enabled: root.batteryLimitSupported && !root.limitBusy
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleBatteryLimit()
        }

        StatRow {
          visible: root.batteryLimitSupported
          label: strings.t("advanced.threshold")
          value: root.batteryLimitThreshold
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Text {
          width: parent.width
          visible: root.limitFailed
          textFormat: Text.PlainText
          text: strings.t("advanced.limitFailed")
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: !root.batteryLimitSupported
          textFormat: Text.PlainText
          text: strings.t("advanced.limitUnsupported")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("advanced.platformTitle")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        StatRow {
          label: strings.t("advanced.platformProfile")
          value: root.gpuMode !== "" ? root.gpuModeLabel(root.gpuMode) : "—"
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("advanced.platformChoices")
          value: root.gpuModeChoices !== "" ? root.gpuModeChoices : "—"
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("advanced.platformHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      // ---------- Diagnostics ----------
      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.currentTab === "diagnostics"

        PanelSectionHeader {
          text: strings.t("diag.hibernation")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: root.hibernationReady ? strings.t("diag.ready") : strings.t("diag.notReady")
          color: root.hibernationReady ? Commons.Color.accent : Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          font.bold: true
        }

        DiagRow {
          ok: root.hibernateState
          label: strings.t("diag.s4")
          detail: root.hibernateState ? strings.t("diag.s4Ok") : strings.t("diag.s4No")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        DiagRow {
          ok: root.hibernateSwap
          label: strings.t("diag.swap")
          detail: root.swapText
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        DiagRow {
          ok: root.hibernateResume
          label: strings.t("diag.resume")
          detail: root.hibernateResume ? strings.t("diag.resumeOk") : strings.t("diag.resumeNo")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        DiagRow {
          ok: root.hibernateInitramfs
          label: strings.t("diag.initramfs")
          detail: root.hibernateInitramfs ? strings.t("diag.initramfsOk") : strings.t("diag.initramfsNo")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        DiagRow {
          ok: root.hibernateService
          label: strings.t("diag.service")
          detail: root.hibernateService ? strings.t("diag.serviceOk") : strings.t("diag.serviceNo")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("diag.system")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        StatRow {
          label: strings.t("diag.cpu")
          value: String(root.statsInfo.cpu_model || root.cpuVendor || "—")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("diag.tlp")
          value: root.available ? strings.t("diag.available") : strings.t("diag.unavailable")
          foreground: root.foreground
          valueColor: root.available ? Commons.Color.accent : Commons.Color.urgent
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("diag.tlpProfile")
          value: root.activeProfile !== "" ? root.currentLabel : "—"
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("diag.gpuMode")
          value: root.gpuMode !== "" ? root.gpuModeLabel(root.gpuMode) : "—"
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("diag.boost")
          value: root.boostAvailable
            ? (root.boostEnabled ? strings.t("diag.enabled") : strings.t("diag.disabled"))
            : "—"
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        StatRow {
          label: strings.t("diag.choices")
          value: root.gpuModeChoices !== "" ? root.gpuModeChoices : "—"
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
      }

      // ---------- Settings ----------
      Column {
        width: parent.width
        spacing: Style.space(8)
        visible: root.currentTab === "settings"

        PanelSectionHeader {
          text: strings.t("tlp.settings.title")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Toggle {
          width: parent.width
          label: strings.t("tlp.settings.percentage")
          description: strings.t("tlp.settings.percentageHint")
          checked: root.showPercentage
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleSetting("showPercentage")
        }

        Toggle {
          width: parent.width
          label: strings.t("tlp.settings.watts")
          description: strings.t("tlp.settings.wattsHint")
          checked: root.showWatts
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleSetting("showWatts")
        }

        PanelSectionHeader {
          text: strings.t("tlp.settings.interval")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Row {
          id: intervalRow
          width: parent.width
          spacing: Style.space(3)

          Repeater {
            model: root.sensorIntervalValues

            Button {
              required property var modelData
              width: (intervalRow.width - intervalRow.spacing * (root.sensorIntervalValues.length - 1)) / root.sensorIntervalValues.length
              text: Commons.I18n.formatNumber(Number(modelData), Number(modelData) < 1 ? 1 : 0) + "s"
              fontSize: Style.font.bodySmall
              horizontalPadding: Style.space(3)
              verticalPadding: Style.space(4)
              bordered: true
              active: Math.abs(root.sensorInterval - Number(modelData)) < 0.001
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.setSensorInterval(Number(modelData))
            }
          }
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("tlp.settings.intervalHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        PanelSectionHeader {
          text: strings.t("tlp.settings.orderTitle")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Column {
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: root.barOrder

            delegate: Item {
              required property string modelData
              required property int index
              width: parent.width
              height: Style.space(30)

              Text {
                id: orderLabel
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - orderButtons.width - Style.space(8)
                textFormat: Text.PlainText
                text: root.barElementLabel(modelData)
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                elide: Text.ElideRight
              }

              Row {
                id: orderButtons
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Button {
                  width: Style.space(30)
                  text: "←"
                  fontSize: Style.font.body
                  horizontalPadding: Style.space(2)
                  verticalPadding: Style.space(2)
                  bordered: true
                  enabled: index > 0
                  opacity: enabled ? 1 : 0.35
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.moveBarElement(index, -1)
                }
                Button {
                  width: Style.space(30)
                  text: "→"
                  fontSize: Style.font.body
                  horizontalPadding: Style.space(2)
                  verticalPadding: Style.space(2)
                  bordered: true
                  enabled: index < root.barOrder.length - 1
                  opacity: enabled ? 1 : 0.35
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: root.moveBarElement(index, 1)
                }
              }
            }
          }
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("tlp.settings.orderHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("tlp.settings.monitorHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }
    }
  }

  component ProfileChoice: BorderSurface {
    id: choice

    property string label: ""
    property string iconText: ""
    property bool selected: false
    property color foreground: Commons.Color.popups.text
    property string fontFamily: Style.font.family

    signal clicked()

    implicitHeight: Style.space(52)
    radius: Style.cornerRadius
    color: !choice.enabled ? "transparent"
      : mouse.pressed ? Style.pressedFillFor(choice.foreground, Commons.Color.accent)
      : choice.selected ? Style.selectedFillFor(choice.foreground, Commons.Color.accent)
      : mouse.containsMouse ? Style.hoverFillFor(choice.foreground, Commons.Color.accent)
      : "transparent"
    borderSpec: mouse.containsMouse
      ? Border.controlSpec("hover-cursor", choice.foreground, Commons.Color.accent)
      : Border.controlSpec("normal", choice.foreground, Commons.Color.accent)
    opacity: choice.enabled ? 1 : 0.55

    Column {
      anchors.centerIn: parent
      spacing: Style.space(2)

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: choice.iconText
        color: choice.selected ? Commons.Color.accent : choice.foreground
        font.family: choice.fontFamily
        font.pixelSize: Style.font.subtitle
      }

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        width: choice.width - Style.space(8)
        textFormat: Text.PlainText
        text: choice.label
        color: choice.selected ? Commons.Color.accent : Qt.darker(choice.foreground, 1.3)
        font.family: choice.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: choice.selected
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
      }
    }

    MouseArea {
      id: mouse
      anchors.fill: parent
      enabled: choice.enabled
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: choice.clicked()
    }

    Accessible.role: Accessible.Button
    Accessible.name: choice.label
    Accessible.onPressAction: choice.clicked()
  }

  component BarText: Item {
    id: barText

    property string text: ""
    property color foreground: Commons.Color.foreground
    property string fontFamily: Style.font.family

    visible: text !== ""

    Text {
      id: barLabel
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: barText.text
      color: barText.foreground
      font.family: barText.fontFamily
      font.pixelSize: Style.bar.iconFont
      renderType: Text.NativeRendering
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: if (root.bar) root.bar.showTooltip(root, root.tooltipText)
      onExited: if (root.bar) root.bar.hideTooltip(root)
      onClicked: function(mouse) {
        if (mouse.button === Qt.RightButton) root.cycleStep(1)
        else root.toggle()
      }
      onWheel: function(wheel) {
        if (wheel.angleDelta.y !== 0) root.cycleStep(wheel.angleDelta.y > 0 ? 1 : -1)
      }
    }
  }

  component DiagRow: Row {
    id: diag

    property bool ok: false
    property string label: ""
    property string detail: ""
    property color foreground: Commons.Color.popups.text
    property string fontFamily: Style.font.family

    width: parent ? parent.width : 0
    spacing: Style.space(8)

    Text {
      textFormat: Text.PlainText
      text: diag.ok ? "✓" : "✗"
      color: diag.ok ? Commons.Color.accent : Commons.Color.urgent
      font.family: diag.fontFamily
      font.pixelSize: Style.font.body
      width: Style.space(16)
    }

    Column {
      width: diag.width - Style.space(24)
      spacing: Style.space(1)

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: diag.label
        color: diag.foreground
        font.family: diag.fontFamily
        font.pixelSize: Style.font.body
      }
      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: diag.detail
        color: Qt.darker(diag.foreground, 1.4)
        font.family: diag.fontFamily
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }
    }
  }

  component StatRow: Item {
    id: stat

    property string label: ""
    property string value: ""
    property color foreground: Commons.Color.popups.text
    property color valueColor: Commons.Color.popups.text
    property string fontFamily: Style.font.family

    width: parent ? parent.width : 0
    implicitHeight: Math.max(statLabel.implicitHeight, statValue.implicitHeight)

    Text {
      id: statLabel
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(0, stat.width * 0.45)
      elide: Text.ElideRight
      text: stat.label
      color: Qt.darker(stat.foreground, 1.4)
      font.family: stat.fontFamily
      font.pixelSize: Style.font.bodySmall
    }

    Text {
      id: statValue
      textFormat: Text.PlainText
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(0, stat.width * 0.55 - Style.space(8))
      horizontalAlignment: Text.AlignRight
      elide: Text.ElideRight
      text: stat.value
      color: stat.valueColor
      font.family: stat.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
    }
  }
}
