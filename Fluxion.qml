import QtQuick
import QtQuick.Controls as QQC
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
  moduleName: "io.github.kostya1f634.fluxion"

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
  property bool boostHelperAvailable: false
  property bool restoreProfilePopup: false
  property bool restoreGpuPopup: false
  property bool restoreBoostPopup: false
  property var presetDraft: null
  property int presetEditIndex: -1
  property var appliedPreset: null
  property var pendingPreset: null
  property var presetSteps: []
  property int presetStep: 0
  property string presetError: ""
  property string failedPresetSetting: ""
  property string restorePresetTab: ""
  readonly property bool presetBusy: pendingPreset !== null
  readonly property string presetStatusText: root.presetBusy ? strings.t("preset.applying")
    : root.presetError === "preset.stepFailed" ? strings.t(root.presetError).arg(strings.t(root.failedPresetSetting))
    : root.presetError !== "" ? strings.t(root.presetError) : ""
  readonly property var presetIcons: ["󰓅", "󰌪", "󰉁", "󰊴", "󰃠", "󰌢", "󰤄", "󰂄"]
  readonly property var savedPresets: root.readPresets(root.powerConfig.savedPresets)
  readonly property var orderedPresetIndexes: root.orderPresets(root.savedPresets)
  readonly property string manualGpuMode: root.gpuModes.indexOf(root.powerConfig.manualGpuMode) >= 0
    ? root.powerConfig.manualGpuMode : ""
  readonly property bool presetWritable: root.powerConfigLoaded && !root.configBusy
    && !root.presetBusy && !root.gpuSwitching
  readonly property bool presetApplicable: root.presetWritable && root.available && !root.gpuFollowTlp
    && !root.switching && !root.autoProfileBusy && !root.boostBusy
    && !root.screenBrightnessBusy && !root.keyboardBrightnessBusy && !root.backendBusy
  readonly property bool presetShown: root.appliedPreset !== null && !root.gpuFollowTlp
    && root.savedPresets.some(function(preset) {
      var applied = root.appliedPreset
      return preset.name === applied.name && preset.icon === applied.icon
        && preset.cpu === applied.cpu && preset.gpu === applied.gpu && preset.boost === applied.boost
        && preset.screen === applied.screen && preset.keyboard === applied.keyboard
    })
    && root.appliedPreset.cpu === root.activeProfile
    && (root.appliedPreset.gpu === null || root.appliedPreset.gpu === root.gpuMode)
    && (root.appliedPreset.boost === null || (root.boostAvailable && root.appliedPreset.boost === root.boostEnabled))
  // Advanced: the shared Omarchy Power Manager config and its backend.
  property var powerConfig: ({})
  property var editConfig: ({})
  property bool powerConfigLoaded: false
  property bool configBusy: false
  property bool configError: false
  property int pendingBatteryLimit: 100
  property bool pendingLimitInitialized: false
  property bool autoProfileBusy: false
  property bool backendBusy: false
  property bool backendError: false
  property bool backendPending: false
  property bool batteryLimitBusy: false
  property bool batteryLimitError: false

  // Bar display options, stored in this widget's shell.json entry. The local
  // object keeps two quick toggles from racing on a stale `settings` echo:
  // every write carries both booleans.
  property var displayOptions: ({
    showPercentage: setting("showPercentage", false) === true,
    showWatts: setting("showWatts", false) === true,
    showGpuIcon: setting("showGpuIcon", true) !== false,
    showTurboIcon: setting("showTurboIcon", true) !== false,
    replaceWithPresetIcon: setting("replaceWithPresetIcon", true) !== false,
    sensorInterval: root.normalizeSensorInterval(setting("sensorInterval", 2)),
    barOrder: root.normalizeBarOrder(setting("barOrder", ["icon", "gpu", "turbo", "watts", "percentage"])),
    backendEnabled: setting("backendEnabled", true) !== false
  })
  readonly property bool showPercentage: root.displayOptions.showPercentage === true
  readonly property bool showWatts: root.displayOptions.showWatts === true
  readonly property bool showGpuIcon: root.displayOptions.showGpuIcon !== false
  readonly property bool showTurboIcon: root.displayOptions.showTurboIcon !== false
  readonly property bool replaceWithPresetIcon: root.displayOptions.replaceWithPresetIcon !== false
  readonly property bool showPresetIcon: root.replaceWithPresetIcon && root.presetShown
  readonly property real sensorInterval: root.normalizeSensorInterval(root.displayOptions.sensorInterval)
  readonly property var barOrder: root.normalizeBarOrder(root.displayOptions.barOrder)
  readonly property bool backendEnabled: root.displayOptions.backendEnabled !== false
  readonly property var sensorIntervalValues: [0.1, 0.2, 0.5, 1, 2, 5, 10]
  readonly property bool advancedUsable: root.presetWritable
  readonly property bool gpuFollowTlp: root.powerConfig.gpuFollowTlp === true
  readonly property real barSpacing: Style.space(4)
  readonly property real barWattsGap: Style.space(3)
  readonly property real gpuIconSlotWidth: Style.bar.iconCanvas
  readonly property real barWattsWidth: wattsMetrics.advanceWidth
  readonly property real barPercentWidth: percentMetrics.advanceWidth
  readonly property int visibleBarElementCount: {
    var count = 0
    for (var i = 0; i < root.barOrder.length; i++)
      if (root.barElementVisible(root.barOrder[i])) count++
    return count
  }
  readonly property real barElementSpan: {
    var total = 0
    var count = 0
    for (var i = 0; i < root.barOrder.length; i++) {
      var element = root.barOrder[i]
      if (!root.barElementVisible(element)) continue
      total += root.vertical ? root.barElementHeight(element) : root.barElementWidth(element)
      count++
    }
    return total + (count > 1 ? root.barSpacing * (count - 1) : 0)
  }
  readonly property real barContentWidth: root.vertical ? root.barSize : root.barElementSpan
  readonly property real barContentHeight: root.vertical ? root.barElementSpan : root.barSize

  readonly property string shownProfile: activeProfile !== "" ? activeProfile : "balanced"
  readonly property color foreground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string currentLabel: root.profileLabel(root.shownProfile)
  readonly property string tooltipText: root.showPresetIcon
    ? strings.t("preset.active").arg(root.appliedPreset.name)
    : root.available ? strings.t("tlp.tooltip").arg(root.currentLabel) : strings.t("tlp.unavailable")

  readonly property bool batteryPresent: {
    var device = UPower.displayDevice
    return !!(device && device.isPresent)
  }
  readonly property bool pluggedIn: !UPower.onBattery
  readonly property real batteryFraction: {
    var device = UPower.displayDevice
    return root.batteryPresent ? Math.max(0, Math.min(1, device.percentage)) : 0
  }
  // A few themes ship warning/urgent almost as grey as the foreground
  // (Bellerophon: #9b917a warning next to #dbc6b3 text), which makes the
  // level look uncoloured. Lift only the saturation, keeping the theme's hue
  // and lightness, so the state still reads as yellow/red without inventing
  // colours that fight the palette.
  function vivid(base, minSaturation) {
    if (!base) return root.foreground
    if (base.hslSaturation >= minSaturation) return base
    return Qt.hsla(base.hslHue, minSaturation, base.hslLightness, base.a)
  }
  readonly property color batteryWarning: root.vivid(Commons.Color.warning, 0.55)
  readonly property color batteryUrgent: root.vivid(Commons.Color.urgent, 0.55)
  // Mode colours: green for the saving modes, the theme accent for balanced,
  // and the urgent colour for performance. The green borrows the accent's
  // lightness and a readable saturation, so it belongs to the theme instead
  // of being a hard-coded swatch.
  function hueColor(base, hue, minSaturation) {
    return Qt.hsla(hue, Math.max(base.hslSaturation, minSaturation),
      Math.max(0.55, Math.min(0.72, base.hslLightness)), base.a)
  }
  readonly property color modeEcoColor: root.hueColor(Commons.Color.accent, 0.37, 0.52)
  readonly property color modeBalancedColor: Commons.Color.accent
  readonly property color modePerformanceColor: root.batteryUrgent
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
    if (percent <= 10) return root.batteryUrgent
    if (percent <= 20) return Util.mix(root.batteryWarning, root.batteryUrgent, 0.55)
    if (percent <= 40) return root.batteryWarning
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
  // Display and keyboard backlight, refreshed while Overview is open so the
  // hardware brightness keys and the sliders stay in agreement.
  property bool screenBrightnessAvailable: false
  property int screenBrightnessPercent: 0
  property bool keyboardBrightnessAvailable: false
  property int keyboardBrightnessLevel: 0
  property int keyboardBrightnessMax: 0
  property bool brightnessError: false
  property bool brightnessRefreshPending: false
  property bool screenBrightnessBusy: false
  property bool keyboardBrightnessBusy: false
  property int keyboardBrightnessRevision: 0
  property int pendingScreenBrightness: -1
  property int pendingKeyboardBrightness: -1
  readonly property int keyboardBrightnessPercent: root.keyboardBrightnessMax > 0
    ? Math.round(root.keyboardBrightnessLevel * 100 / root.keyboardBrightnessMax)
    : 0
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
  readonly property bool batteryLimitSupported: String(root.statsInfo.battery_limit_supported || "") === "1"
  readonly property int hardwareBatteryLimit: Number(root.statsInfo.battery_limit || 100)
  readonly property bool batteryProtectionChecked: root.pendingBatteryLimit < 100
  readonly property bool configDirty: root.powerConfigLoaded
    && JSON.stringify(root.editConfig) !== JSON.stringify(root.powerConfig)
  readonly property bool sleepManagementEnabled: root.getEdit("sleepManagement", false) === true
  readonly property var actionOptions: [
    { value: "ignore", label: strings.t("advanced.action.ignore") },
    { value: "suspend", label: strings.t("advanced.action.suspend") },
    { value: "hybrid-sleep", label: strings.t("advanced.action.hybridSleep") },
    { value: "hibernate", label: strings.t("advanced.action.hibernate") },
    { value: "suspend-then-hibernate", label: strings.t("advanced.action.suspendThenHibernate") },
    { value: "poweroff", label: strings.t("advanced.action.poweroff") }
  ]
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
  readonly property string cpuFanText: root.formatRpm(root.statsInfo.cpu_fan_rpm)
  readonly property string gpuTempText: root.formatTemperature(root.statsInfo.gpu_temp_mc)
  readonly property string gpuFreqText: root.formatGpuFrequency(root.statsInfo.gpu_freq_hz)
  readonly property string gpuFanText: root.formatRpm(root.statsInfo.gpu_fan_rpm)
  readonly property bool hibernateState: String(root.statsInfo.hibernate_state || "") === "1"
  readonly property bool hibernateSwap: String(root.statsInfo.hibernate_swap_ok || "") === "1"
  readonly property bool hibernateResume: String(root.statsInfo.hibernate_resume || "") === "1"
  readonly property bool hibernateInitramfs: String(root.statsInfo.hibernate_initramfs || "") === "1"
  readonly property bool hibernateService: String(root.statsInfo.hibernate_service || "") === "1"
  readonly property string lockdownText: String(root.statsInfo.lockdown || "")
  readonly property bool lockdownActive: root.lockdownText.indexOf("[integrity]") !== -1
    || root.lockdownText.indexOf("[confidentiality]") !== -1
  readonly property string s4Detail: {
    if (root.hibernateState) return strings.t("diag.s4Ok")
    if (root.lockdownActive) return strings.t("diag.s4Lockdown")
    return strings.t("diag.s4No")
  }
  readonly property bool hibernationReady: root.hibernateState && root.hibernateSwap
    && root.hibernateResume && root.hibernateInitramfs && root.hibernateService
  readonly property string swapText: {
    var swap = Number(root.statsInfo.swap_total_kb)
    var all = Number(root.statsInfo.swap_all_kb)
    var mem = Number(root.statsInfo.mem_total_kb)
    if (!isFinite(swap) || swap <= 0) return "—"
    var swapText = Commons.I18n.formatNumber(swap / 1048576, 2) + " GiB"
    var memText = isFinite(mem) && mem > 0
      ? Commons.I18n.formatNumber(mem / 1048576, 2) + " GiB"
      : "—"
    if (isFinite(all) && all > swap + 1024) {
      return strings.t("diag.swapDetail")
        .arg(swapText)
        .arg(Commons.I18n.formatNumber(all / 1048576, 2) + " GiB")
        .arg(memText)
    }
    return strings.t("diag.swapDetailPlain").arg(swapText).arg(memText)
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
  readonly property string brightnessScript: {
    var url = String(Qt.resolvedUrl("scripts/brightness.sh"))
    if (url.indexOf("file://") === 0) url = url.substring(7)
    try { return decodeURIComponent(url) } catch (e) { return url }
  }
  readonly property string configScript: {
    var url = String(Qt.resolvedUrl("scripts/config.sh")).replace(/^file:\/\//, "")
    try { return decodeURIComponent(url) } catch (e) { return url }
  }
  readonly property string powerConfigPath: (Quickshell.env("HOME") || "") + "/.config/fluxion.json"
  readonly property string powerApplyHelper: "/usr/local/libexec/fluxion/apply"
  readonly property string powerBoostHelper: "/usr/local/libexec/fluxion/boost"
  readonly property string powerLimitHelper: "/usr/local/libexec/fluxion/limit"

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

  function profileColor(name) {
    switch (name) {
      case "power-saver": return root.modeEcoColor
      case "performance": return root.modePerformanceColor
      default: return root.modeBalancedColor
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

  function refreshBrightness() {
    if (brightnessStatusProc.running) {
      root.brightnessRefreshPending = true
      return
    }
    brightnessStatusProc.keyboardRevision = root.keyboardBrightnessRevision
    brightnessStatusProc.command = ["bash", root.brightnessScript, "status"]
    brightnessStatusProc.running = true
  }

  function applyBrightness(raw, keyboardRevision) {
    var screenOk = false
    var keyboardOk = false
    var screenPercent = 0
    var keyboardLevel = 0
    var keyboardMax = 0
    var lines = String(raw || "").trim().split("\n")
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      if (fields[0] === "screen" && fields.length >= 5) {
        var max = Number(fields[4])
        var current = Number(fields[3])
        if (isFinite(max) && max > 0) {
          screenOk = true
          screenPercent = Number(fields[2])
          if (!isFinite(screenPercent)) screenPercent = current * 100 / max
          screenPercent = Math.max(0, Math.min(100, Math.round(screenPercent)))
        }
      } else if (fields[0] === "kbd" && fields.length >= 5) {
        var kbdMax = Number(fields[4])
        var kbdLevel = Number(fields[3])
        if (isFinite(kbdMax) && kbdMax > 0) {
          keyboardOk = true
          keyboardMax = Math.round(kbdMax)
          keyboardLevel = Math.max(0, Math.min(keyboardMax,
            Math.round(isFinite(kbdLevel) ? kbdLevel : 0)))
        }
      }
    }
    root.screenBrightnessAvailable = screenOk
    root.screenBrightnessPercent = screenPercent
    root.keyboardBrightnessAvailable = keyboardOk
    root.keyboardBrightnessMax = keyboardMax
    // A status read can finish after a newer keyboard write has started or completed.
    if (!root.keyboardBrightnessBusy && keyboardRevision === root.keyboardBrightnessRevision)
      root.keyboardBrightnessLevel = keyboardLevel
  }

  function startScreenBrightness(percent) {
    root.brightnessError = false
    root.screenBrightnessBusy = true
    screenBrightnessProc.command = ["bash", root.brightnessScript, "set-screen", String(percent)]
    screenBrightnessProc.running = true
  }

  function commitScreenBrightness(value) {
    if (root.presetBusy) return
    var percent = Math.max(1, Math.min(100, Math.round(Number(value) || 1)))
    root.screenBrightnessPercent = percent
    if (root.screenBrightnessBusy) {
      root.pendingScreenBrightness = percent
      return
    }
    root.startScreenBrightness(percent)
  }

  function finishScreenBrightness(exitCode) {
    root.screenBrightnessBusy = false
    if (exitCode !== 0) root.brightnessError = true
    if (root.pendingScreenBrightness >= 0) {
      var next = root.pendingScreenBrightness
      root.pendingScreenBrightness = -1
      Qt.callLater(function() { root.startScreenBrightness(next) })
    } else if (exitCode === 0) {
      root.refreshBrightness()
    }
  }

  function startKeyboardBrightness(level) {
    root.brightnessError = false
    root.keyboardBrightnessBusy = true
    root.keyboardBrightnessRevision += 1
    keyboardBrightnessProc.command = ["bash", root.brightnessScript, "set-keyboard", String(level)]
    keyboardBrightnessProc.running = true
  }

  function setKeyboardBrightness(value) {
    if (root.presetBusy || !root.keyboardBrightnessAvailable || root.keyboardBrightnessMax <= 0) return
    var level = Math.max(0, Math.min(root.keyboardBrightnessMax, Math.round(Number(value) || 0)))
    if (level === root.keyboardBrightnessLevel && !root.brightnessError) return
    root.keyboardBrightnessLevel = level
    if (root.keyboardBrightnessBusy) {
      root.pendingKeyboardBrightness = level
      return
    }
    root.startKeyboardBrightness(level)
  }

  function finishKeyboardBrightness(exitCode) {
    root.keyboardBrightnessRevision += 1
    if (exitCode !== 0) root.brightnessError = true
    if (root.pendingKeyboardBrightness >= 0) {
      Qt.callLater(function() {
        var next = root.pendingKeyboardBrightness
        root.pendingKeyboardBrightness = -1
        root.startKeyboardBrightness(next)
      })
    } else {
      root.keyboardBrightnessBusy = false
      root.refreshBrightness()
    }
  }

  function refreshStats() {
    if (statsProc.running) return
    statsProc.running = true
  }

  function applyStats(raw) {
    var next = root.parseTabbed(raw)
    if (Object.keys(next).length > 0) {
      root.statsInfo = next
      root.restoreManualGpu()
      if (!root.pendingLimitInitialized && String(next.battery_limit_supported || "") === "1" && next.battery_limit !== undefined) {
        root.pendingBatteryLimit = root.clampBatteryLimit(Number(next.battery_limit))
        root.pendingLimitInitialized = true
      }
    }
  }

  function refreshStatus() {
    if (statusProc.running) return
    statusProc.running = true
  }

  function applyStatus(raw) {
    var next = root.parseTabbed(raw)
    if (Object.keys(next).length === 0) return
    var merged = Object.assign({}, root.statsInfo)
    for (var key in next) merged[key] = next[key]
    root.statsInfo = merged
    root.restoreManualGpu()
  }

  function defaultPowerConfig() {
    return {
      version: 1,
      enabled: true,
      sleepManagement: false,
      gpuFollowTlp: false,
      manualGpuMode: "",
      savedPresets: [],
      batteryThreshold: 30,
      profiles: { ac: "balanced", batteryHigh: "power-saver", batteryLow: "power-saver" },
      brightness: { auto: false, ac: 80, batteryHigh: 50, batteryLow: 30 },
      idle: {
        ac: { sleepAfterMinutes: 30, afterSleep: "suspend", hibernateAfterMinutes: 60 },
        batteryHigh: { sleepAfterMinutes: 15, afterSleep: "suspend", hibernateAfterMinutes: 30 },
        batteryLow: { sleepAfterMinutes: 5, afterSleep: "suspend", hibernateAfterMinutes: 15 }
      },
      lid: {
        ignoreLidClose: false,
        ac: { action: "suspend" },
        batteryHigh: { action: "suspend" },
        batteryLow: { action: "suspend" }
      },
      appearance: { showPercentage: true },
      notifications: { profileChanges: true, thresholdCrossing: true, hibernationWarning: true }
    }
  }

  function mergePowerConfig(target, source) {
    var result = {}
    var key
    for (key in target) {
      if (!source || !source.hasOwnProperty(key)) result[key] = target[key]
      else if (target[key] && typeof target[key] === "object" && !Array.isArray(target[key])
          && source[key] && typeof source[key] === "object" && !Array.isArray(source[key]))
        result[key] = root.mergePowerConfig(target[key], source[key])
      else result[key] = source[key]
    }
    if (source) for (key in source) if (!target.hasOwnProperty(key)) result[key] = source[key]
    return result
  }

  function cloneConfig(value) {
    return JSON.parse(JSON.stringify(value || {}))
  }

  function readPowerConfig(raw) {
    var parsed = {}
    try { parsed = JSON.parse(String(raw || "{}")) } catch (e) { parsed = {} }
    var merged = root.mergePowerConfig(root.defaultPowerConfig(), parsed)
    var firstRead = !root.powerConfigLoaded
    var edits = root.changedConfigFields()
    root.powerConfig = merged
    root.editConfig = Object.assign(root.cloneConfig(merged), edits)
    root.powerConfigLoaded = true
    if (firstRead) root.applyAutoProfile(false)
    root.restoreManualGpu()
  }

  function refreshPowerConfig() {
    if (!root.configBusy && !configReadProc.running) configReadProc.running = true
  }

  function getEdit(path, fallback) {
    var parts = String(path || "").split(".")
    var value = root.editConfig
    for (var i = 0; i < parts.length; i++) {
      if (!value || value[parts[i]] === undefined) return fallback
      value = value[parts[i]]
    }
    return value
  }

  function setEdit(path, value) {
    if (!root.powerConfigLoaded) return
    var next = root.cloneConfig(root.editConfig)
    var parts = String(path || "").split(".")
    var target = next
    for (var i = 0; i < parts.length - 1; i++) {
      if (!target[parts[i]] || typeof target[parts[i]] !== "object") target[parts[i]] = {}
      target = target[parts[i]]
    }
    target[parts[parts.length - 1]] = value
    root.editConfig = next
  }

  function clampBatteryLimit(value) {
    var limit = Number(value)
    if (!isFinite(limit)) return 100
    return Math.max(50, Math.min(100, Math.round(limit)))
  }

  function setPendingBatteryLimit(value) {
    root.pendingBatteryLimit = root.clampBatteryLimit(value)
    root.pendingLimitInitialized = true
  }

  function toggleBatteryProtection() {
    if (!root.batteryLimitSupported) return
    root.setBatteryProtection(!root.batteryProtectionChecked)
  }

  function setBatteryProtection(enabled) {
    if (!root.batteryLimitSupported) return
    root.setPendingBatteryLimit(enabled ? 80 : 100)
    root.applyBatteryLimit()
  }

  function applyBatteryLimit() {
    if (!root.batteryLimitSupported || root.batteryLimitBusy) return
    var batteryPath = String(root.statsInfo.battery_path || "")
    if (batteryPath === "") return
    root.batteryLimitError = false
    root.batteryLimitBusy = true
    batteryLimitProc.command = ["pkexec", root.powerLimitHelper,
      String(root.pendingBatteryLimit), batteryPath]
    batteryLimitProc.running = true
  }

  function applyConfig() {
    if (!root.advancedUsable) return
    root.writeConfig(root.changedConfigFields(), true)
  }

  function changedConfigFields() {
    var patch = {}
    for (var key in root.editConfig) {
      if (JSON.stringify(root.editConfig[key]) !== JSON.stringify(root.powerConfig[key]))
        patch[key] = root.editConfig[key]
    }
    return patch
  }

  function writeConfig(patch, applyBackend) {
    root.configError = false
    root.configBusy = true
    configWriteProc.patch = patch
    configWriteProc.applyBackend = applyBackend
    configWriteProc.running = true
  }

  function setBackendEnabled(value) {
    var enabled = value === true
    if (root.backendBusy || root.configBusy || root.presetBusy || enabled === root.backendEnabled) return
    root.backendBusy = true
    root.backendError = false
    root.backendPending = enabled
    backendProc.command = ["pkexec", root.powerApplyHelper,
      enabled ? root.powerConfigPath : "--disable"]
    backendProc.running = true
  }

  function autoState() {
    if (!UPower.onBattery) return "ac"
    var threshold = Number(root.powerConfig.batteryThreshold || 30)
    return root.batteryFraction * 100 <= threshold ? "batteryLow" : "batteryHigh"
  }

  function autoProfileForState(state) {
    var profiles = root.powerConfig.profiles || {}
    var profile = String(profiles[state] || "")
    return ["power-saver", "balanced", "performance"].indexOf(profile) !== -1 ? profile : ""
  }

  function applyAutoProfile(force) {
    if (root.previewMode || !root.backendEnabled) return
    if (!root.powerConfigLoaded || !root.powerConfig.enabled) return
    var profile = root.autoProfileForState(root.autoState())
    if (profile === "" || root.autoProfileBusy || root.switching || root.presetBusy) return
    if (!force && profile === root.activeProfile) return
    root.autoProfileBusy = true
    autoProfileProc.profile = profile
    autoProfileProc.command = ["tlpctl", "set", profile]
    autoProfileProc.running = true
  }

  function formatTemperature(milliC) {
    var value = Number(milliC)
    if (!isFinite(value) || value <= 0) return "—"
    return Commons.I18n.formatNumber(Math.round(value / 1000)) + " °C"
  }

  function formatRpm(raw) {
    if (raw === undefined || raw === null || String(raw).trim() === "") return "—"
    var value = Number(raw)
    if (!isFinite(value) || value < 0) return "—"
    return Commons.I18n.formatNumber(Math.round(value)) + " RPM"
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
    var known = ["icon", "gpu", "turbo", "watts", "percentage"]
    var source = Array.isArray(value) ? value : (typeof value === "string" ? value.split(",") : [])
    var order = []
    for (var i = 0; i < source.length; i++) {
      var element = String(source[i]).trim()
      if (known.indexOf(element) !== -1 && order.indexOf(element) === -1) order.push(element)
    }
    if (order.indexOf("icon") === -1) order.unshift("icon")
    var insertAt = order.indexOf("icon") + 1
    if (order.indexOf("gpu") === -1) order.splice(insertAt++, 0, "gpu")
    if (order.indexOf("turbo") === -1) order.splice(insertAt++, 0, "turbo")
    for (var j = 0; j < known.length; j++) {
      if (order.indexOf(known[j]) === -1) order.push(known[j])
    }
    return order
  }

  function barElementLabel(element) {
    switch (element) {
      case "watts": return strings.t("tlp.settings.orderWatts")
      case "percentage": return strings.t("tlp.settings.orderCharge")
      case "gpu": return strings.t("tlp.settings.orderGpu")
      case "turbo": return strings.t("tlp.settings.orderTurbo")
      default: return strings.t("tlp.settings.orderIcon")
    }
  }

  function barElementVisible(element) {
    if (element === "watts") return root.showWatts && root.powerText !== ""
    if (element === "percentage") return root.showPercentage && root.batteryPercentText !== ""
    if (element === "gpu") return !root.showPresetIcon && root.showGpuIcon && root.gpuModesAvailable
    if (element === "turbo") return !root.showPresetIcon && root.showTurboIcon && root.boostAvailable
    return true
  }

  function barElementWidth(element) {
    if (!root.barElementVisible(element)) return 0
    if (root.vertical) return root.barSize
    if (element === "watts") return root.barWattsWidth + root.barWattsGap
    if (element === "percentage") return root.barPercentWidth
    if (element === "gpu") return root.gpuIconSlotWidth
    return Style.bar.iconSlot
  }

  // In a vertical bar the text labels rotate 90 degrees, so their length runs
  // along the bar and becomes their height; icons stay one bar-thickness tall.
  function barElementHeight(element) {
    if (!root.barElementVisible(element)) return 0
    if (!root.vertical) return root.barSize
    if (element === "watts") return Math.max(root.barSize, Math.ceil(root.barWattsWidth) + Style.space(6))
    if (element === "percentage") return Math.max(root.barSize, Math.ceil(root.barPercentWidth) + Style.space(6))
    return root.barSize
  }

  function setBarOrder(value) {
    var next = {
      showPercentage: root.showPercentage,
      showWatts: root.showWatts,
      showGpuIcon: root.showGpuIcon,
      showTurboIcon: root.showTurboIcon,
      replaceWithPresetIcon: root.replaceWithPresetIcon,
      sensorInterval: root.sensorInterval,
      barOrder: root.normalizeBarOrder(value),
      backendEnabled: root.backendEnabled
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

  function gpuModeBarIcon(mode) {
    switch (mode) {
      case "quiet": return "󰈐"
      case "performance": return "󱓞"
      default: return "󰢮"
    }
  }

  function gpuModeName(mode) {
    switch (mode) {
      case "quiet": return "Quiet"
      case "performance": return "Performance"
      default: return "Balanced"
    }
  }

  function gpuModeColor(mode) {
    switch (mode) {
      case "quiet": return root.modeEcoColor
      case "performance": return root.modePerformanceColor
      default: return root.modeBalancedColor
    }
  }

  function setGpuMode(mode) {
    if (root.gpuFollowTlp || !root.presetWritable || root.backendBusy) return
    if (!root.gpuModesAvailable) return
    if (root.gpuModes.indexOf(String(mode)) === -1) return
    root.showAppliedPreset(null)
    root.startGpuMode(mode, true)
  }

  function startGpuMode(mode, remember) {
    root.gpuSwitchFailed = false
    root.gpuSwitching = true
    root.pendingGpuMode = mode
    gpuActionProc.remember = remember
    root.restoreGpuPopup = remember && root.opened
    gpuActionProc.command = ["asusctl", "profile", "set", root.gpuModeName(mode)]
    gpuActionProc.running = true
  }

  function restoreManualGpu() {
    if (root.previewMode || root.gpuFollowTlp || !root.presetWritable || root.backendBusy
        || !root.gpuModesAvailable || root.manualGpuMode === "" || root.manualGpuMode === root.gpuMode
        || gpuRestoreCooldown.running) return
    gpuRestoreCooldown.start()
    root.startGpuMode(root.manualGpuMode, false)
  }

  function readPresets(value) {
    if (!Array.isArray(value)) return []
    return value.slice(0, 40).filter(function(preset) {
      return preset && typeof preset.name === "string" && preset.name.trim() !== ""
        && preset.name.length <= 48 && !/[<>]/.test(preset.name)
        && root.presetIcons.indexOf(preset.icon) >= 0 && root.profiles.indexOf(preset.cpu) >= 0
        && (preset.gpu === null || root.gpuModes.indexOf(preset.gpu) >= 0)
        && (preset.boost === null || typeof preset.boost === "boolean")
        && (preset.screen === null || (Number.isInteger(preset.screen) && preset.screen >= 1 && preset.screen <= 100))
        && (preset.keyboard === null || (Number.isInteger(preset.keyboard)
          && preset.keyboard >= 0 && preset.keyboard <= 2147483647))
    })
  }

  function orderPresets(presets) {
    return presets.map(function(preset, index) { return index }).sort(function(left, right) {
      var a = presets[left]
      var b = presets[right]
      var cpuOrder = root.profiles.indexOf(a.cpu) - root.profiles.indexOf(b.cpu)
      var gpuOrder = Math.max(0, root.gpuModes.indexOf(a.gpu)) - Math.max(0, root.gpuModes.indexOf(b.gpu))
      var boostOrder = Number(a.boost === true) - Number(b.boost === true)
      return cpuOrder || gpuOrder || boostOrder || left - right
    })
  }

  function editPreset(index) {
    root.presetError = ""
    root.failedPresetSetting = ""
    root.presetEditIndex = index
    root.presetDraft = index >= 0 ? root.cloneConfig(root.savedPresets[index]) : {
      name: "",
      icon: root.presetIcons[0],
      cpu: root.shownProfile,
      gpu: root.gpuModesAvailable ? (root.gpuMode || "balanced") : null,
      boost: root.boostAvailable ? root.boostEnabled : null,
      screen: root.screenBrightnessAvailable ? Math.max(1, root.screenBrightnessPercent) : null,
      keyboard: root.keyboardBrightnessAvailable ? root.keyboardBrightnessLevel : null
    }
  }

  function changePreset(key, value) {
    var next = Object.assign({}, root.presetDraft)
    next[key] = value
    root.presetDraft = next
  }

  function savePreset(remove) {
    if (!root.presetWritable || root.presetDraft === null) return
    var next = root.savedPresets.slice()
    var index = root.presetEditIndex
    var preset = Object.assign({}, root.presetDraft, { name: root.presetDraft.name.trim() })
    if (remove) next.splice(index, 1)
    else {
      if (root.readPresets([preset]).length === 0
          || next.some(function(item, i) { return i !== index && item.name === preset.name })) {
        root.presetError = "preset.invalidName"
        return
      }
      if (index < 0) next.push(preset)
      else next[index] = preset
    }
    root.presetError = ""
    root.writeConfig({ savedPresets: next }, false)
  }

  function applyPreset(preset) {
    if (!root.presetApplicable) return
    root.failedPresetSetting = ""
    if ((preset.gpu !== null && !root.gpuModesAvailable)
        || (preset.boost !== null && !root.boostAvailable)
        || (preset.screen !== null && !root.screenBrightnessAvailable)
        || (preset.keyboard !== null && (!root.keyboardBrightnessAvailable
          || preset.keyboard > root.keyboardBrightnessMax))) {
      root.presetError = "preset.hardwareUnavailable"
      return
    }
    var steps = []
    if (preset.cpu !== root.activeProfile)
      steps.push({ label: "preset.cpu", command: ["tlpctl", "set", preset.cpu] })
    if (preset.boost !== null)
      steps.push({ label: "cpu.turbo", command: root.boostCommand(preset.boost) })
    if (preset.screen !== null)
      steps.push({ label: "tlp.overview.screenBrightness",
        command: ["bash", root.brightnessScript, "set-screen", String(preset.screen)] })
    if (preset.keyboard !== null)
      steps.push({ label: "tlp.overview.keyboardBrightness",
        command: ["bash", root.brightnessScript, "set-keyboard", String(preset.keyboard)] })
    if (preset.gpu !== null)
      steps.push({ label: "preset.gpu", command: ["asusctl", "profile", "set", root.gpuModeName(preset.gpu)] })

    root.presetError = ""
    root.showAppliedPreset(null)
    root.restorePresetTab = root.opened ? root.currentTab : ""
    root.pendingPreset = preset
    root.presetSteps = steps
    root.presetStep = 0
    root.runPresetStep()
  }

  function runPresetStep() {
    if (root.presetStep < root.presetSteps.length) {
      presetProc.command = root.presetSteps[root.presetStep].command
      presetProc.running = true
    } else if (root.pendingPreset.gpu !== null) {
      root.writeConfig({ manualGpuMode: root.pendingPreset.gpu }, false)
    } else {
      root.finishPreset("")
    }
  }

  function finishPreset(error) {
    if (error === "") root.showAppliedPreset(root.pendingPreset)
    root.presetError = error
    root.pendingPreset = null
    root.presetSteps = []
    if (root.restorePresetTab !== "" && !root.opened) root.openTab(root.restorePresetTab)
    root.restorePresetTab = ""
    root.refreshProfile()
    root.refreshStats()
    root.refreshBrightness()
  }

  function showAppliedPreset(preset) {
    root.appliedPreset = preset
    if (!root.bar || typeof root.bar.moduleWidgets !== "function") return
    var widgets = root.bar.moduleWidgets(root.moduleName)
    for (var i = 0; i < widgets.length; i++) {
      if (widgets[i] && widgets[i] !== root) widgets[i].appliedPreset = preset
    }
  }

  function boostCommand(enabled) {
    if (root.boostHelperAvailable && root.boostBackend !== "")
      return ["pkexec", root.powerBoostHelper, root.boostBackend, enabled ? "1" : "0"]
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
    if (root.gpuFollowTlp || root.presetBusy) return
    if (!root.boostAvailable || root.boostBusy) return
    root.boostFailed = false
    root.boostBusy = true
    root.boostPending = !root.boostEnabled
    root.restoreBoostPopup = root.opened
    boostActionProc.command = root.boostCommand(root.boostPending)
    boostActionProc.running = true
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
    var current = root.settings || {}
    var entry = { id: root.moduleName }
    for (var key in current) {
      if (key !== "id") entry[key] = current[key]
    }
    entry.showPercentage = next.showPercentage
    entry.showWatts = next.showWatts
    entry.showGpuIcon = next.showGpuIcon
    entry.showTurboIcon = next.showTurboIcon
    entry.replaceWithPresetIcon = next.replaceWithPresetIcon
    entry.sensorInterval = next.sensorInterval
    entry.barOrder = next.barOrder
    entry.backendEnabled = next.backendEnabled

    // Persist through the bar's scoped run() capability instead of reaching
    // into the host Bar/Shell. Only changed keys are written; --json keeps
    // booleans, numbers and arrays their real types instead of strings.
    var id = Util.shellQuote(root.moduleName)
    var commands = []
    function write(key, value) {
      var text
      if (typeof value === "boolean") text = value ? "true" : "false"
      else if (typeof value === "number") text = String(value)
      else text = Util.shellQuote(String(value))
      commands.push("omarchy bar set " + id + " " + key + " " + text + " --json")
    }
    if (current.showPercentage !== next.showPercentage) write("showPercentage", next.showPercentage)
    if (current.showWatts !== next.showWatts) write("showWatts", next.showWatts)
    if (current.showGpuIcon !== next.showGpuIcon) write("showGpuIcon", next.showGpuIcon)
    if (current.showTurboIcon !== next.showTurboIcon) write("showTurboIcon", next.showTurboIcon)
    if ((current.replaceWithPresetIcon !== false) !== next.replaceWithPresetIcon)
      write("replaceWithPresetIcon", next.replaceWithPresetIcon)
    if (root.normalizeSensorInterval(current.sensorInterval) !== root.normalizeSensorInterval(next.sensorInterval))
      write("sensorInterval", root.normalizeSensorInterval(next.sensorInterval))
    if (JSON.stringify(root.normalizeBarOrder(current.barOrder)) !== JSON.stringify(root.normalizeBarOrder(next.barOrder)))
      write("barOrder", JSON.stringify(root.normalizeBarOrder(next.barOrder)))
    if (current.backendEnabled !== next.backendEnabled) write("backendEnabled", next.backendEnabled)

    root.settings = entry
    if (commands.length > 0 && root.bar && typeof root.bar.run === "function")
      root.bar.run(commands.join(" && "))
  }

  // Persist a display option in shell.json and apply it here at once, as the
  // clock's format switch does. All values go into every write so a second
  // change moments later cannot drop the first one.
  function toggleSetting(name) {
    if (name !== "showPercentage" && name !== "showWatts"
        && name !== "showGpuIcon" && name !== "showTurboIcon" && name !== "replaceWithPresetIcon") return
    var next = {
      showPercentage: root.showPercentage,
      showWatts: root.showWatts,
      showGpuIcon: root.showGpuIcon,
      showTurboIcon: root.showTurboIcon,
      replaceWithPresetIcon: root.replaceWithPresetIcon,
      sensorInterval: root.sensorInterval,
      barOrder: root.barOrder,
      backendEnabled: root.backendEnabled
    }
    next[name] = !next[name]
    root.displayOptions = next
    root.persistSettings(next)
  }

  function setSensorInterval(value) {
    var next = {
      showPercentage: root.showPercentage,
      showWatts: root.showWatts,
      showGpuIcon: root.showGpuIcon,
      showTurboIcon: root.showTurboIcon,
      replaceWithPresetIcon: root.replaceWithPresetIcon,
      sensorInterval: root.normalizeSensorInterval(value),
      barOrder: root.barOrder,
      backendEnabled: root.backendEnabled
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
    if (tab === "advanced") root.refreshPowerConfig()
  }

  function open() {
    root.openTab("overview")
  }

  function close() {
    root.opened = false
    if (!root.configBusy) root.presetDraft = null
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function toggleTab(tab) {
    if (root.opened && root.currentTab === tab) root.close()
    else root.openTab(tab)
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
    if (root.switching || root.presetBusy || !root.available) return
    if (name === root.activeProfile) {
      root.close()
      return
    }

    root.showAppliedPreset(null)
    root.switchFailed = false
    root.switching = true
    root.pendingProfile = name
    root.restoreProfilePopup = root.opened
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
      "--app-name", "Fluxion",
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
    root.refreshPowerConfig()
    root.refreshBrightness()
    boostHelperCheck.running = true
  }

  onPluggedInChanged: {
    root.applyAutoProfile(false)
    if (root.manualGpuMode !== "" && !root.gpuFollowTlp) root.refreshStatus()
  }
  onBatteryFractionChanged: root.applyAutoProfile(false)
  onCurrentTabChanged: {
    if (tabsFlick) Qt.callLater(tabsFlick.revealSelected)
    if (root.currentTab === "presets") root.refreshBrightness()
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
  implicitHeight: root.barContentHeight

  // Third-party widgets only receive underFullscreen when they opt in.
  readonly property bool acceptsUnderFullscreen: true

  Accessible.role: Accessible.Button
  Accessible.name: root.tooltipText
  Accessible.onPressAction: root.toggle()

  Grid {
    id: barRow
    anchors.centerIn: parent
    width: root.barContentWidth
    height: root.barContentHeight
    columns: root.vertical ? 1 : Math.max(1, root.visibleBarElementCount)
    spacing: root.barSpacing

    Repeater {
      model: root.barOrder

      delegate: Loader {
        required property string modelData

        width: root.barElementWidth(modelData)
        height: root.barElementHeight(modelData)
        visible: root.barElementVisible(modelData)
        sourceComponent: modelData === "watts" ? wattsPart
          : modelData === "percentage" ? percentPart
          : modelData === "gpu" ? gpuPart
          : modelData === "turbo" ? turboPart
          : iconPart
      }
    }
  }

  TextMetrics {
    id: wattsMetrics
    font.family: root.fontFamily
    font.pixelSize: Style.bar.iconFont
    text: root.showWatts ? root.powerText : ""
  }

  TextMetrics {
    id: percentMetrics
    font.family: root.fontFamily
    font.pixelSize: Style.bar.iconFont
    text: root.showPercentage ? root.batteryPercentText : ""
  }

  Component {
    id: wattsPart

    BarText {
      text: root.showWatts ? root.powerText : ""
      foreground: root.batteryColor
      fontFamily: root.fontFamily
      textRotation: root.vertical ? 90 : 0
    }
  }

  Component {
    id: percentPart

    BarText {
      text: root.showPercentage ? root.batteryPercentText : ""
      foreground: root.batteryColor
      fontFamily: root.fontFamily
      textRotation: root.vertical ? 90 : 0
    }
  }

  Component {
    id: iconPart

    BarIconButton {
      bar: root.bar
      text: root.showPresetIcon ? root.appliedPreset.icon : root.profileIcon(root.shownProfile)
      labelText: ""
      foreground: root.showPresetIcon ? root.foreground : root.profileColor(root.shownProfile)
      tooltipText: root.tooltipText
      onPressed: function(mouseButton) {
        if (mouseButton === Qt.RightButton) root.cycleStep(1)
        else root.toggleTab(root.showPresetIcon ? "presets" : "overview")
      }
      onWheelMoved: function(delta) {
        if (delta !== 0) root.cycleStep(delta > 0 ? 1 : -1)
      }
    }
  }

  Component {
    id: gpuPart

    BarIconButton {
      bar: root.bar
      text: root.gpuModeBarIcon(root.gpuMode)
      labelText: ""
      foreground: root.gpuModeColor(root.gpuMode)
      tooltipText: strings.t("gpu.barTooltip").arg(root.gpuModeLabel(root.gpuMode))
      onPressed: function(mouseButton) {
        if (mouseButton === Qt.LeftButton) root.openTab("gpu")
      }
    }
  }

  Component {
    id: turboPart

    BarIconButton {
      bar: root.bar
      text: root.boostEnabled ? "󰉁" : "󰉃"
      labelText: ""
      foreground: root.boostEnabled ? Commons.Color.accent : Commons.Color.muted
      tooltipText: strings.t(root.boostEnabled ? "cpu.turboOn" : "cpu.turboOff")
      onPressed: function(mouseButton) {
        if (mouseButton === Qt.LeftButton) root.openTab("cpu")
      }
    }
  }

  Commons.ShellIpc {
    target: "io.github.kostya1f634.fluxion"

    function open() { root.open() }
    function close() { root.close() }
    function toggle() { root.toggle() }
    function cycle() { root.cycleStep(1) }
    function refresh() { root.broadcast("refreshProfile") }
    function showOverview() { root.openTab("overview") }
    function showGpu() { root.openTab("gpu") }
    function showCpu() { root.openTab("cpu") }
    function showPresets() { root.openTab("presets") }
    function showAdvanced() { root.openTab("advanced") }
    function showDiag() { root.openTab("diagnostics") }
    function showSettings() { root.openTab("settings") }
    function togglePercentage() { root.toggleSetting("showPercentage") }
    function toggleWatts() { root.toggleSetting("showWatts") }
    function toggleGpuIcon() { root.toggleSetting("showGpuIcon") }
    function toggleTurboIcon() { root.toggleSetting("showTurboIcon") }
    function sensorInterval(seconds: string) { root.setSensorInterval(seconds) }
    function setBarOrder(order: string) { root.setBarOrder(order) }
    function gpuQuiet() { root.setGpuMode("quiet") }
    function gpuBalanced() { root.setGpuMode("balanced") }
    function gpuPerformance() { root.setGpuMode("performance") }
    function toggleBoost() { root.toggleBoost() }
    function toggleBatteryProtection() { root.toggleBatteryProtection() }
    function toggleChargeLimit() { root.toggleBatteryProtection() }
    function toggleBackend() { root.setBackendEnabled(!root.backendEnabled) }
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
      } else {
        root.switchFailed = true
        root.notifyFailure()
        root.refreshProfile()
      }
      if (root.restoreProfilePopup && !root.opened) root.opened = true
      root.restoreProfilePopup = false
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
    running: root.opened && root.currentTab === "overview"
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

  Process {
    id: brightnessStatusProc
    property int keyboardRevision: 0
    command: ["bash", root.brightnessScript, "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyBrightness(text, brightnessStatusProc.keyboardRevision)
    }
    onExited: function(exitCode) {
      if (root.brightnessRefreshPending) {
        root.brightnessRefreshPending = false
        Qt.callLater(root.refreshBrightness)
      }
    }
  }

  Process {
    id: screenBrightnessProc
    onExited: function(exitCode) { root.finishScreenBrightness(exitCode) }
  }

  Process {
    id: keyboardBrightnessProc
    onExited: function(exitCode) { root.finishKeyboardBrightness(exitCode) }
  }

  // Follow hardware brightness keys in the Overview and profile editor.
  Timer {
    id: brightnessTimer
    interval: root.sensorInterval * 1000
    repeat: true
    triggeredOnStart: true
    running: root.opened && (root.currentTab === "overview" || root.currentTab === "presets")
    onTriggered: root.refreshBrightness()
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

  Process {
    id: statusProc
    command: ["bash", root.statsScript, "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
  }

  // Feeds the GPU/Turbo icons while the popup is closed; the full telemetry
  // timer takes over when it is open.
  Timer {
    id: statusTimer
    interval: root.sensorInterval * 1000
    repeat: true
    triggeredOnStart: true
    running: !root.opened && (root.showGpuIcon || root.showTurboIcon || root.appliedPreset !== null
      || (root.manualGpuMode !== "" && !root.gpuFollowTlp))
    onTriggered: root.refreshStatus()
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
    id: boostHelperCheck
    command: ["/usr/bin/test", "-x", root.powerBoostHelper]
    onExited: function(exitCode) { root.boostHelperAvailable = exitCode === 0 }
  }

  Process {
    id: gpuActionProc
    property bool remember: false
    onExited: function(exitCode) {
      var target = root.pendingGpuMode
      root.pendingGpuMode = ""
      root.gpuSwitching = false
      if (exitCode === 0) {
        var next = Object.assign({}, root.statsInfo)
        next.platform_profile = target
        root.statsInfo = next
        root.gpuSwitchFailed = false
        if (gpuActionProc.remember) root.writeConfig({ manualGpuMode: target }, false)
      } else {
        root.gpuSwitchFailed = true
      }
      if (root.restoreGpuPopup && !root.opened) root.opened = true
      root.restoreGpuPopup = false
      root.refreshStats()
    }
  }

  Timer {
    id: gpuRestoreCooldown
    interval: 5000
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
      if (root.restoreBoostPopup && !root.opened) root.opened = true
      root.restoreBoostPopup = false
      root.refreshStats()
    }
  }

  Process {
    id: configReadProc
    command: ["bash", "-c", "cat \"$HOME/.config/fluxion.json\" 2>/dev/null || echo '{}'"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.readPowerConfig(text)
    }
  }

  Process {
    id: configWriteProc
    property var patch: ({})
    property bool applyBackend: false
    command: ["bash", root.configScript, JSON.stringify(patch), JSON.stringify(root.defaultPowerConfig()),
      JSON.stringify(patch.savedPresets === undefined ? {} : { savedPresets: root.powerConfig.savedPresets })]
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.configBusy = false
        root.configError = true
        if (root.presetBusy) root.finishPreset("preset.saveFailed")
        else if (configWriteProc.patch.manualGpuMode !== undefined) root.gpuSwitchFailed = true
        else if (configWriteProc.patch.savedPresets !== undefined) {
          root.presetError = "preset.saveFailed"
          root.refreshPowerConfig()
        }
        return
      }
      root.powerConfig = Object.assign({}, root.powerConfig, configWriteProc.patch)
      root.editConfig = Object.assign({}, root.editConfig, configWriteProc.patch)
      if (configWriteProc.patch.savedPresets !== undefined) {
        root.presetDraft = null
        root.presetEditIndex = -1
      }
      if (root.backendEnabled && configWriteProc.applyBackend) applyProc.running = true
      else root.configBusy = false
      if (root.presetBusy) root.finishPreset("")
      root.broadcast("refreshPowerConfig")
    }
  }

  Process {
    id: presetProc
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.failedPresetSetting = root.presetSteps[root.presetStep].label
        root.finishPreset("preset.stepFailed")
        return
      }
      root.presetStep += 1
      Qt.callLater(root.runPresetStep)
    }
  }

  Process {
    id: applyProc
    command: ["pkexec", root.powerApplyHelper, root.powerConfigPath]
    onExited: function(exitCode) {
      root.configBusy = false
      if (exitCode !== 0) {
        root.configError = true
        return
      }
      root.applyAutoProfile(true)
      root.refreshStats()
    }
  }

  Process {
    id: batteryLimitProc
    onExited: function(exitCode) {
      root.batteryLimitBusy = false
      if (exitCode !== 0) {
        root.batteryLimitError = true
        if (root.statsInfo.battery_limit !== undefined) {
          root.pendingBatteryLimit = root.clampBatteryLimit(Number(root.statsInfo.battery_limit))
          root.pendingLimitInitialized = true
        }
      }
      root.refreshStats()
    }
  }

  Process {
    id: backendProc
    onExited: function(exitCode) {
      root.backendBusy = false
      if (exitCode !== 0) {
        root.backendError = true
        return
      }
      var next = {
        showPercentage: root.showPercentage,
        showWatts: root.showWatts,
        showGpuIcon: root.showGpuIcon,
        showTurboIcon: root.showTurboIcon,
        replaceWithPresetIcon: root.replaceWithPresetIcon,
        sensorInterval: root.sensorInterval,
        barOrder: root.barOrder,
        backendEnabled: root.backendPending
      }
      root.displayOptions = next
      root.persistSettings(next)
      if (root.backendPending) {
        root.refreshPowerConfig()
        root.refreshStats()
        root.applyAutoProfile(true)
      }
    }
  }

  Process {
    id: autoProfileProc
    property string profile: ""
    onExited: function(exitCode) {
      root.autoProfileBusy = false
      if (exitCode === 0 && autoProfileProc.profile !== "") {
        root.activeProfile = autoProfileProc.profile
        root.available = true
      }
      autoProfileProc.profile = ""
    }
  }

  KeyboardPanel {
    id: editorPanel
    anchorItem: barRow
    bar: root.bar
    owner: root
    open: root.opened && root.currentTab === "presets" && root.presetDraft !== null
    focusTarget: presetName
    contentWidth: editorPanel.fittedContentWidth(Style.space(420))
    contentHeight: editorPanel.fittedContentHeight(presetEditor.implicitHeight)

    Flickable {
      id: editorScroll
      anchors.fill: parent
      contentWidth: width
      contentHeight: presetEditor.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      interactive: contentHeight > height
      QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

      Column {
        id: presetEditor
        width: editorScroll.width
        spacing: Style.space(6)
        enabled: root.presetWritable

        TextField {
          id: presetName
          width: parent.width
          maximumLength: 48
          placeholderText: strings.t("preset.name")
          Accessible.name: placeholderText
          foreground: Commons.Color.popups.text
          text: root.presetDraft ? root.presetDraft.name : ""
          onTextEdited: root.changePreset("name", text)
          Keys.onEscapePressed: root.presetDraft = null
        }

        ConfigAction {
          label: strings.t("preset.cpu")
          options: root.profiles.map(function(mode) { return { value: mode, label: root.profileLabel(mode) } })
          value: root.presetDraft ? root.presetDraft.cpu : ""
          onChanged: function(value) { root.changePreset("cpu", value) }
        }

        ConfigAction {
          label: strings.t("preset.gpu")
          options: root.gpuModes.map(function(mode) { return { value: mode, label: root.gpuModeLabel(mode) } })
          value: root.presetDraft ? root.presetDraft.gpu || "" : ""
          usable: root.gpuModesAvailable
          onChanged: function(value) { root.changePreset("gpu", value) }
        }

        ConfigToggle {
          label: strings.t("cpu.turbo")
          checked: root.presetDraft !== null && root.presetDraft.boost === true
          usable: root.boostAvailable
          onToggled: root.changePreset("boost", !checked)
        }

        ConfigToggle {
          id: changePresetScreen
          label: strings.t("preset.changeScreen")
          checked: root.presetDraft !== null && root.presetDraft.screen !== null
          usable: checked || root.screenBrightnessAvailable
          onToggled: root.changePreset("screen", checked ? null : Math.max(1, root.screenBrightnessPercent))
        }

        ConfigNumber {
          visible: changePresetScreen.checked
          label: strings.t("preset.screen")
          value: root.presetDraft ? root.presetDraft.screen || 1 : 1
          from: 1
          to: 100
          usable: root.screenBrightnessAvailable
          onModified: function(value) { root.changePreset("screen", value) }
        }

        ConfigToggle {
          id: changePresetKeyboard
          label: strings.t("preset.changeKeyboard")
          checked: root.presetDraft !== null && root.presetDraft.keyboard !== null
          usable: checked || root.keyboardBrightnessAvailable
          onToggled: root.changePreset("keyboard", checked ? null : root.keyboardBrightnessLevel)
        }

        ConfigNumber {
          visible: changePresetKeyboard.checked
          label: strings.t("tlp.overview.keyboardBrightness")
          value: root.presetDraft ? root.presetDraft.keyboard || 0 : 0
          to: root.keyboardBrightnessMax
          usable: root.keyboardBrightnessAvailable
          onModified: function(value) { root.changePreset("keyboard", value) }
        }

        Text {
          textFormat: Text.PlainText
          text: strings.t("preset.icon")
          color: Commons.Color.popups.text
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }

        Grid {
          id: iconPicker
          width: parent.width
          spacing: Style.space(4)
          columns: 4

          Repeater {
            model: root.presetIcons
            delegate: Button {
              required property string modelData
              required property int index
              width: (iconPicker.width - (iconPicker.columns - 1) * iconPicker.spacing) / iconPicker.columns
              text: modelData
              Accessible.name: strings.t("preset.iconNumber").arg(index + 1)
              active: root.presetDraft !== null && root.presetDraft.icon === modelData
              bordered: true
              onClicked: root.changePreset("icon", modelData)
            }
          }
        }

        Text {
          width: parent.width
          visible: root.presetError !== ""
          textFormat: Text.PlainText
          text: visible ? strings.t(root.presetError) : ""
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
        }

        Row {
          width: parent.width
          spacing: Style.space(6)

          Button {
            text: strings.t("preset.save")
            bordered: true
            enabled: root.presetDraft !== null && root.presetDraft.name.trim() !== ""
            onClicked: root.savePreset(false)
          }

          Button {
            text: strings.t("preset.cancel")
            onClicked: {
              root.presetDraft = null
              root.presetError = ""
            }
          }

          Button {
            visible: root.presetEditIndex >= 0
            text: strings.t("preset.delete")
            onClicked: root.savePreset(true)
          }
        }
      }
    }
  }

  PopupCard {
    id: card
    anchorItem: barRow
    bar: root.bar
    owner: root
    open: root.opened && !editorPanel.open
    contentWidth: card.fittedContentWidth(Style.space(420))
    contentHeight: card.fittedContentHeight(contentColumn.implicitHeight)

    Flickable {
      id: contentFlick
      anchors.fill: parent
      contentWidth: width
      contentHeight: contentColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      interactive: contentHeight > height
      QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

    Column {
      id: contentColumn
      width: contentFlick.width
      spacing: Style.space(10)

      Flickable {
        id: tabsFlick
        width: parent.width
        height: tabs.implicitHeight + Style.space(4)
        contentWidth: tabs.implicitWidth
        contentHeight: tabs.implicitHeight
        clip: true
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentWidth > width

        function revealSelected() {
          if (width <= 0 || contentWidth <= width) {
            contentX = 0
            return
          }
          var items = tabs.children
          for (var i = 0; i < items.length; i++) {
            var item = items[i]
            if (!item || item.selected !== true) continue
            var left = item.x
            var right = left + item.width
            if (left < contentX) contentX = left
            else if (right > contentX + width)
              contentX = Math.min(contentWidth - width, right - width)
            return
          }
        }

        ButtonGroup {
          id: tabs
          width: implicitWidth
          height: implicitHeight
          options: [
            { value: "overview", label: strings.t("tlp.tab.overview") },
            { value: "gpu", label: strings.t("tlp.tab.gpu") },
            { value: "cpu", label: strings.t("tlp.tab.cpu") },
            { value: "presets", label: strings.t("tlp.tab.presets") },
            { value: "advanced", label: strings.t("tlp.tab.advanced") },
            { value: "diagnostics", label: strings.t("tlp.tab.diag") },
            { value: "settings", label: strings.t("tlp.tab.settings") }
          ]
          value: root.currentTab
          foreground: root.foreground
          background: "transparent"
          fontFamily: root.fontFamily
          fontSize: Style.font.bodySmall
          onChanged: function(value) {
            root.currentTab = value
            Qt.callLater(tabsFlick.revealSelected)
          }
        }

        QQC.ScrollBar.horizontal: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

        // A MouseArea on top of the chips receives the wheel before the
        // popup's vertical Flickable. acceptedButtons: NoButton lets clicks and
        // hover pass through to the tabs below.
        MouseArea {
          width: parent.width
          height: tabs.implicitHeight
          y: 0
          acceptedButtons: Qt.NoButton
          onWheel: function(event) {
            if (tabsFlick.contentWidth <= tabsFlick.width) return
            var delta = event.angleDelta.y !== 0
              ? event.angleDelta.y / 120 * Style.space(60)
              : (event.pixelDelta.x !== 0 ? event.pixelDelta.x : event.pixelDelta.y)
            if (delta === 0) return
            tabsFlick.contentX = Math.max(0, Math.min(tabsFlick.contentWidth - tabsFlick.width,
              tabsFlick.contentX - delta))
            event.accepted = true
          }
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: root.currentTab === "presets"

        Repeater {
          model: root.orderedPresetIndexes
          delegate: Item {
            id: presetRow
            required property int modelData
            readonly property var preset: root.savedPresets[modelData]
            width: parent.width
            implicitHeight: presetChoice.implicitHeight

            ProfileChoice {
              id: presetChoice
              readonly property var preset: presetRow.preset
              anchors.fill: parent
              label: preset.name
              iconText: preset.icon
              detailsInset: editPresetButton.width + Style.space(4)
              details: [
                "CPU · " + root.profileShortLabel(preset.cpu),
                "GPU · " + (preset.gpu === null ? "—" : root.gpuModeLabel(preset.gpu)),
                strings.t("cpu.turbo") + " · " + (preset.boost === null ? "—"
                  : strings.t(preset.boost ? "diag.enabled" : "diag.disabled")),
                strings.t("tlp.overview.screenBrightness") + " · "
                  + (preset.screen === null ? strings.t("preset.unchanged") : Commons.I18n.formatNumber(preset.screen) + "%"),
                strings.t("tlp.overview.keyboardBrightness") + " · "
                  + (preset.keyboard === null ? strings.t("preset.unchanged") : Commons.I18n.formatNumber(preset.keyboard))
              ].join("\n")
              selected: root.presetShown && root.appliedPreset.name === preset.name
              enabled: root.presetApplicable
              onClicked: root.applyPreset(presetRow.preset)
            }

            Button {
              id: editPresetButton
              anchors.top: parent.top
              anchors.right: parent.right
              anchors.margins: Style.space(4)
              width: Style.space(30)
              height: width
              horizontalPadding: 0
              verticalPadding: 0
              iconText: "󰒓"
              tooltipText: strings.t("preset.edit")
              Accessible.name: tooltipText
              foreground: Commons.Color.popups.text
              focusable: true
              enabled: root.presetWritable
              onClicked: root.editPreset(presetRow.modelData)
            }
          }
        }

        Text {
          width: parent.width
          visible: root.gpuFollowTlp || root.presetBusy || root.presetError !== "" || !root.available
          textFormat: Text.PlainText
          text: root.gpuFollowTlp ? strings.t("preset.followTlp")
            : root.presetStatusText !== "" ? root.presetStatusText : strings.t("tlp.unavailable")
          color: root.presetError === "" ? Commons.Color.popups.text : Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
        }

        Button {
          width: parent.width
          visible: root.presetDraft === null
          enabled: root.presetWritable && root.savedPresets.length < 40
          bordered: true
          text: strings.t("preset.new")
          onClicked: root.editPreset(-1)
        }


      }

      // ---------- Overview: profiles at the top, battery below ----------
      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.currentTab === "overview"

        Flickable {
          width: parent.width
          height: overviewPresets.implicitHeight + (interactive ? Style.space(6) : 0)
          contentWidth: overviewPresets.implicitWidth
          contentHeight: height
          visible: root.orderedPresetIndexes.length > 0
          interactive: contentWidth > width
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.HorizontalFlick
          QQC.ScrollBar.horizontal: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

          Row {
            id: overviewPresets
            spacing: Style.space(6)

            Repeater {
              model: root.orderedPresetIndexes

              Button {
                required property int modelData
                readonly property var preset: root.savedPresets[modelData]
                width: Style.space(36)
                height: width
                horizontalPadding: 0
                verticalPadding: 0
                iconText: preset.icon
                tooltipText: preset.name
                Accessible.name: preset.name
                foreground: Commons.Color.popups.text
                fontFamily: root.fontFamily
                selected: root.presetShown && root.appliedPreset.name === preset.name
                bordered: true
                focusable: true
                enabled: root.presetApplicable
                onClicked: root.applyPreset(preset)
              }
            }
          }
        }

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
                iconColor: root.profileColor(modelData)
                selected: root.activeProfile === modelData
                foreground: root.foreground
                fontFamily: root.fontFamily
                enabled: root.available && !root.switching && !root.presetBusy
                onClicked: root.setProfile(modelData)
              }
            }
          }
        }

        Text {
          width: parent.width
          visible: root.presetStatusText !== ""
          textFormat: Text.PlainText
          text: root.presetStatusText
          color: root.presetError === "" ? Commons.Color.popups.text : Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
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
              iconColor: root.gpuModeColor(modelData)
              selected: root.gpuMode === modelData
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: root.gpuModesAvailable && root.presetWritable && !root.gpuFollowTlp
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
          enabled: root.boostAvailable && !root.boostBusy && !root.gpuFollowTlp && !root.presetBusy
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleBoost()
        }

        Text {
          width: parent.width
          visible: root.gpuFollowTlp
          textFormat: Text.PlainText
          text: strings.t("gpu.followHint")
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

        PanelSeparator {
          visible: root.screenBrightnessAvailable || root.keyboardBrightnessAvailable
          foreground: root.foreground
        }

        Column {
          width: parent.width
          spacing: Style.space(8)
          visible: root.screenBrightnessAvailable || root.keyboardBrightnessAvailable

          PanelSectionHeader {
            text: strings.t("tlp.overview.brightness")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Column {
            width: parent.width
            spacing: Style.space(4)
            visible: root.screenBrightnessAvailable

            Item {
              width: parent.width
              implicitHeight: Math.max(screenBrightnessLabel.implicitHeight,
                screenBrightnessValue.implicitHeight)

              Text {
                id: screenBrightnessLabel
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: strings.t("tlp.overview.screenBrightness")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
              }

              Text {
                id: screenBrightnessValue
                anchors.right: parent.right
                anchors.rightMargin: Style.space(6)
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: Math.round(screenBrightnessSlider.dragging
                  ? screenBrightnessSlider.liveValue
                  : root.screenBrightnessPercent) + "%"
                color: Qt.darker(root.foreground, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            PanelSlider {
              id: screenBrightnessSlider
              width: parent.width
              bar: root.bar
              minimum: 1
              maximum: 100
              step: 1
              integer: true
              tickCount: 11
              value: root.screenBrightnessPercent
              onMoved: function(value) { root.screenBrightnessPercent = Math.round(value) }
              onReleased: function(value) { root.commitScreenBrightness(value) }
            }
          }

          Column {
            width: parent.width
            spacing: Style.space(4)
            visible: root.keyboardBrightnessAvailable

            Item {
              width: parent.width
              implicitHeight: Math.max(keyboardBrightnessLabel.implicitHeight,
                keyboardBrightnessValue.implicitHeight)

              Text {
                id: keyboardBrightnessLabel
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: strings.t("tlp.overview.keyboardBrightness")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
              }

              Text {
                id: keyboardBrightnessValue
                anchors.right: parent.right
                anchors.rightMargin: Style.space(6)
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: Math.round(keyboardBrightnessSlider.dragging
                  ? keyboardBrightnessSlider.liveValue * 100 / Math.max(1, root.keyboardBrightnessMax)
                  : root.keyboardBrightnessPercent) + "%"
                color: Qt.darker(root.foreground, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            PanelSlider {
              id: keyboardBrightnessSlider
              width: parent.width
              bar: root.bar
              minimum: 0
              maximum: Math.max(1, root.keyboardBrightnessMax)
              step: 1
              integer: true
              tickCount: Math.min(11, root.keyboardBrightnessMax + 1)
              value: root.keyboardBrightnessLevel
              onMoved: function(value) { root.setKeyboardBrightness(value) }
            }
          }

          Text {
            width: parent.width
            visible: root.brightnessError
            textFormat: Text.PlainText
            text: strings.t("tlp.overview.brightnessFailed")
            color: Commons.Color.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }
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
              iconColor: root.gpuModeColor(modelData)
              selected: root.gpuMode === modelData
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: root.gpuModesAvailable && root.presetWritable && !root.gpuFollowTlp
              onClicked: root.setGpuMode(modelData)
            }
          }
        }

        Text {
          width: parent.width
          visible: root.gpuFollowTlp
          textFormat: Text.PlainText
          text: strings.t("gpu.followHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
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
        StatRow {
          label: strings.t("gpu.fan")
          value: root.gpuFanText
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
          enabled: root.boostAvailable && !root.boostBusy && !root.gpuFollowTlp && !root.presetBusy
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleBoost()
        }

        Text {
          width: parent.width
          visible: root.boostAvailable && !root.gpuFollowTlp
          textFormat: Text.PlainText
          text: strings.t("cpu.turboAuthHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: root.gpuFollowTlp
          textFormat: Text.PlainText
          text: strings.t("gpu.followHint")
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
        StatRow {
          label: strings.t("cpu.fan")
          value: root.cpuFanText
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
      }

      // ---------- Advanced: the Omarchy Power Manager settings, 1:1 ----------
      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.currentTab === "advanced"

        Toggle {
          width: parent.width
          label: strings.t("advanced.backend")
          description: strings.t("advanced.backendHint")
          checked: root.backendEnabled
          enabled: !root.backendBusy && !root.configBusy
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.setBackendEnabled(!root.backendEnabled)
        }

        Text {
          width: parent.width
          visible: root.backendError
          textFormat: Text.PlainText
          text: strings.t("advanced.backendError")
          color: Commons.Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          visible: !root.backendEnabled
          textFormat: Text.PlainText
          text: strings.t("advanced.backendDisabledHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Toggle {
          width: parent.width
          label: strings.t("advanced.autoManagement")
          description: strings.t("advanced.autoManagementHint")
          checked: root.getEdit("enabled", true) === true
          enabled: root.advancedUsable
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.setEdit("enabled", !(root.getEdit("enabled", true) === true))
        }

        Toggle {
          width: parent.width
          label: strings.t("advanced.gpuFollow")
          description: strings.t("advanced.gpuFollowHint")
          checked: root.getEdit("gpuFollowTlp", false) === true
          enabled: root.advancedUsable
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.setEdit("gpuFollowTlp", !(root.getEdit("gpuFollowTlp", false) === true))
        }

        Toggle {
          width: parent.width
          label: strings.t("advanced.sleepManagement")
          description: strings.t("advanced.sleepManagementHint")
          checked: root.sleepManagementEnabled
          enabled: root.advancedUsable
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.setEdit("sleepManagement", !root.sleepManagementEnabled)
        }

        Text {
          width: parent.width
          visible: !root.sleepManagementEnabled
          textFormat: Text.PlainText
          text: strings.t("advanced.sleepManagementOffHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("advanced.batteryTitle")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        ConfigToggle {
          label: strings.t("advanced.preventDegradation")
          checked: root.batteryProtectionChecked
          usable: root.batteryLimitSupported && !root.batteryLimitBusy
          foreground: root.foreground
          fontFamily: root.fontFamily
          onToggled: root.setBatteryProtection(!root.batteryProtectionChecked)
        }

        ConfigNumber {
          visible: root.batteryProtectionChecked
          label: strings.t("advanced.chargeCutoff")
          value: root.pendingBatteryLimit
          from: 50
          to: 100
          usable: root.batteryLimitSupported && !root.batteryLimitBusy
          foreground: root.foreground
          fontFamily: root.fontFamily
          onModified: function(value) { root.setPendingBatteryLimit(value) }
        }

        Button {
          width: parent.width
          visible: root.batteryLimitSupported && root.pendingLimitInitialized
            && root.pendingBatteryLimit !== root.hardwareBatteryLimit
          text: strings.t("advanced.applyLimit")
          fontSize: Style.font.bodySmall
          foreground: root.foreground
          fontFamily: root.fontFamily
          bordered: true
          enabled: !root.batteryLimitBusy
          onClicked: root.applyBatteryLimit()
        }

        Text {
          width: parent.width
          visible: root.batteryLimitError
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
          text: strings.t("advanced.idleAC")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        ConfigNumber {
          label: strings.t("advanced.minutesBeforeSleep")
          value: Number(root.getEdit("idle.ac.sleepAfterMinutes", 30))
          from: 0
          to: 600
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onModified: function(value) { root.setEdit("idle.ac.sleepAfterMinutes", value) }
        }
        ConfigAction {
          label: strings.t("advanced.actionOnIdle")
          value: String(root.getEdit("idle.ac.afterSleep", "suspend"))
          options: root.actionOptions
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onChanged: function(value) { root.setEdit("idle.ac.afterSleep", value) }
        }
        ConfigNumber {
          label: strings.t("advanced.hibernateAfter")
          value: Number(root.getEdit("idle.ac.hibernateAfterMinutes", 60))
          from: 0
          to: 600
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onModified: function(value) { root.setEdit("idle.ac.hibernateAfterMinutes", value) }
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("advanced.idleBatteryHigh")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        ConfigNumber {
          label: strings.t("advanced.minutesBeforeSleep")
          value: Number(root.getEdit("idle.batteryHigh.sleepAfterMinutes", 15))
          from: 0
          to: 600
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onModified: function(value) { root.setEdit("idle.batteryHigh.sleepAfterMinutes", value) }
        }
        ConfigAction {
          label: strings.t("advanced.actionOnIdle")
          value: String(root.getEdit("idle.batteryHigh.afterSleep", "suspend"))
          options: root.actionOptions
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onChanged: function(value) { root.setEdit("idle.batteryHigh.afterSleep", value) }
        }
        ConfigNumber {
          label: strings.t("advanced.hibernateAfter")
          value: Number(root.getEdit("idle.batteryHigh.hibernateAfterMinutes", 30))
          from: 0
          to: 600
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onModified: function(value) { root.setEdit("idle.batteryHigh.hibernateAfterMinutes", value) }
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("advanced.idleBatteryLow")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        ConfigNumber {
          label: strings.t("advanced.minutesBeforeSleep")
          value: Number(root.getEdit("idle.batteryLow.sleepAfterMinutes", 5))
          from: 0
          to: 600
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onModified: function(value) { root.setEdit("idle.batteryLow.sleepAfterMinutes", value) }
        }
        ConfigAction {
          label: strings.t("advanced.actionOnIdle")
          value: String(root.getEdit("idle.batteryLow.afterSleep", "suspend"))
          options: root.actionOptions
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onChanged: function(value) { root.setEdit("idle.batteryLow.afterSleep", value) }
        }
        ConfigNumber {
          label: strings.t("advanced.hibernateAfter")
          value: Number(root.getEdit("idle.batteryLow.hibernateAfterMinutes", 15))
          from: 0
          to: 600
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onModified: function(value) { root.setEdit("idle.batteryLow.hibernateAfterMinutes", value) }
        }

        PanelSeparator {
          foreground: root.foreground
        }

        PanelSectionHeader {
          text: strings.t("advanced.lidTitle")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }
        ConfigToggle {
          label: strings.t("advanced.ignoreLid")
          checked: root.getEdit("lid.ignoreLidClose", false) === true
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onToggled: root.setEdit("lid.ignoreLidClose", !(root.getEdit("lid.ignoreLidClose", false) === true))
        }
        ConfigAction {
          label: strings.t("advanced.lidAC")
          value: String(root.getEdit("lid.ac.action", "suspend"))
          options: root.actionOptions
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onChanged: function(value) { root.setEdit("lid.ac.action", value) }
        }
        ConfigAction {
          label: strings.t("advanced.lidBatteryHigh")
          value: String(root.getEdit("lid.batteryHigh.action", "suspend"))
          options: root.actionOptions
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onChanged: function(value) { root.setEdit("lid.batteryHigh.action", value) }
        }
        ConfigAction {
          label: strings.t("advanced.lidBatteryLow")
          value: String(root.getEdit("lid.batteryLow.action", "suspend"))
          options: root.actionOptions
          usable: root.advancedUsable && root.sleepManagementEnabled
          foreground: root.foreground
          fontFamily: root.fontFamily
          onChanged: function(value) { root.setEdit("lid.batteryLow.action", value) }
        }

        PanelSeparator {
          foreground: root.foreground
        }

        Button {
          width: parent.width
          text: root.configBusy
            ? strings.t("advanced.applying")
            : strings.t("advanced.applyAll")
          fontSize: Style.font.body
          foreground: root.foreground
          fontFamily: root.fontFamily
          bordered: true
          active: root.configDirty
          enabled: root.advancedUsable
          onClicked: root.applyConfig()
        }

        Text {
          width: parent.width
          visible: root.configError
          textFormat: Text.PlainText
          text: strings.t("advanced.applyFailed")
          color: Commons.Color.urgent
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
          detail: root.s4Detail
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
          label: strings.t("diag.lockdown")
          value: root.lockdownText !== "" ? root.lockdownText : "—"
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
        spacing: Style.space(4)
        visible: root.currentTab === "settings"

        PanelSectionHeader {
          text: strings.t("tlp.settings.title")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Text {
          width: parent.width
          visible: root.vertical
          textFormat: Text.PlainText
          text: strings.t("tlp.settings.verticalHint")
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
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

        Toggle {
          width: parent.width
          label: strings.t("tlp.settings.gpuIcon")
          description: strings.t("tlp.settings.gpuIconHint")
          checked: root.showGpuIcon
          enabled: root.gpuModesAvailable
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleSetting("showGpuIcon")
        }

        Toggle {
          width: parent.width
          label: strings.t("tlp.settings.turboIcon")
          description: strings.t("tlp.settings.turboIconHint")
          checked: root.showTurboIcon
          enabled: root.boostAvailable
          opacity: enabled ? 1 : 0.55
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleSetting("showTurboIcon")
        }

        Toggle {
          width: parent.width
          label: strings.t("tlp.settings.presetIcon")
          description: strings.t("tlp.settings.presetIconHint")
          checked: root.replaceWithPresetIcon
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: root.toggleSetting("replaceWithPresetIcon")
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
              verticalPadding: Style.space(2)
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
              height: Style.space(26)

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
                  width: Style.space(26)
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
                  width: Style.space(26)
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
  }

  component ProfileChoice: BorderSurface {
    id: choice

    property string label: ""
    property string iconText: ""
    property string details: ""
    property real detailsInset: 0
    property color iconColor: Commons.Color.accent
    property bool selected: false
    property color foreground: Commons.Color.popups.text
    property string fontFamily: Style.font.family

    signal clicked()

    implicitHeight: Math.max(Style.space(52), detailsText.implicitHeight + Style.space(12))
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
      anchors.left: parent.left
      anchors.right: detailsText.visible ? detailsText.left : parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(2)

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: choice.iconText
        color: choice.iconColor
        font.family: choice.fontFamily
        font.pixelSize: Style.font.subtitle
      }

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - Style.space(8)
        textFormat: Text.PlainText
        text: choice.label
        color: choice.selected ? choice.iconColor : Qt.darker(choice.foreground, 1.3)
        font.family: choice.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: choice.selected
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
      }
    }

    Text {
      id: detailsText
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8) + choice.detailsInset
      anchors.verticalCenter: parent.verticalCenter
      width: visible ? Math.round(choice.width * 0.57) : 0
      visible: choice.details !== ""
      textFormat: Text.PlainText
      text: choice.details
      color: choice.foreground
      font.family: choice.fontFamily
      font.pixelSize: Style.font.caption
      wrapMode: Text.Wrap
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
    Accessible.description: choice.details
    Accessible.onPressAction: choice.clicked()
  }

  component BarText: Item {
    id: barText

    property string text: ""
    property color foreground: Commons.Color.foreground
    property string fontFamily: Style.font.family
    property real textRotation: 0

    visible: text !== ""
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: root.toggleTab("overview")

    Text {
      id: barLabel
      anchors.centerIn: parent
      rotation: barText.textRotation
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
        else root.toggleTab("overview")
      }
      onWheel: function(wheel) {
        if (wheel.angleDelta.y !== 0) root.cycleStep(wheel.angleDelta.y > 0 ? 1 : -1)
      }
    }
  }

  component ConfigToggle: Item {
    id: configToggle

    property string label: ""
    property bool checked: false
    property bool usable: true
    property color foreground: Commons.Color.popups.text
    property string fontFamily: Style.font.family
    signal toggled()

    width: parent ? parent.width : 0
    implicitHeight: Style.space(32)
    enabled: usable
    opacity: usable ? 1 : 0.55

    Text {
      anchors.left: parent.left
      anchors.right: switchItem.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: configToggle.label
      color: configToggle.foreground
      font.family: configToggle.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    ToggleSwitch {
      id: switchItem
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      checked: configToggle.checked
      interactive: false
      foreground: configToggle.foreground
      accent: Commons.Color.accent
    }

    MouseArea {
      anchors.fill: parent
      enabled: configToggle.usable
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: configToggle.toggled()
    }
  }

  component ConfigNumber: Item {
    id: configNumber

    property string label: ""
    property int value: 0
    property int from: 0
    property int to: 600
    property int stepSize: 1
    property bool usable: true
    property color foreground: Commons.Color.popups.text
    property string fontFamily: Style.font.family
    signal modified(int value)

    width: parent ? parent.width : 0
    implicitHeight: Style.space(38)
    enabled: usable
    opacity: usable ? 1 : 0.55

    Text {
      anchors.left: parent.left
      anchors.right: numberField.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: configNumber.label
      color: configNumber.foreground
      font.family: configNumber.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    NumberField {
      id: numberField
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      label: ""
      fieldWidth: Style.space(84)
      fontSize: Style.font.bodySmall
      value: configNumber.value
      from: configNumber.from
      to: configNumber.to
      stepSize: configNumber.stepSize
      foreground: configNumber.foreground
      fontFamily: configNumber.fontFamily
      onModified: function(value) { configNumber.modified(value) }
    }
  }

  component ConfigAction: Item {
    id: configAction

    property string label: ""
    property string value: ""
    property var options: []
    property bool usable: true
    property color foreground: Commons.Color.popups.text
    property string fontFamily: Style.font.family
    signal changed(string value)

    width: parent ? parent.width : 0
    implicitHeight: Style.space(38)
    enabled: usable
    opacity: usable ? 1 : 0.55

    Text {
      anchors.left: parent.left
      anchors.right: actionDropdown.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: configAction.label
      color: configAction.foreground
      font.family: configAction.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    Dropdown {
      id: actionDropdown
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(184)
      showLabel: false
      rowHeight: Style.space(30)
      popupRowHeight: Style.space(28)
      options: configAction.options
      value: configAction.value
      foreground: configAction.foreground
      fontFamily: configAction.fontFamily
      onChanged: function(value) { configAction.changed(value) }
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
