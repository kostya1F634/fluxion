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

  // Bar display options, stored in this widget's shell.json entry. The local
  // object keeps two quick toggles from racing on a stale `settings` echo:
  // every write carries both booleans.
  property var displayOptions: ({
    showPercentage: setting("showPercentage", false) === true,
    showWatts: setting("showWatts", false) === true
  })
  readonly property bool showPercentage: root.displayOptions.showPercentage === true
  readonly property bool showWatts: root.displayOptions.showWatts === true

  readonly property string shownProfile: activeProfile !== "" ? activeProfile : "balanced"
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string currentLabel: root.profileLabel(root.shownProfile)
  readonly property string tooltipText: strings.t("tlp.tooltip").arg(root.currentLabel)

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
  readonly property string overviewPercentText: root.batteryPercentText !== ""
    ? root.batteryPercentText
    : String(root.batteryInfo.percentage || "")
  readonly property string overviewPowerText: {
    var raw = String(root.batteryInfo.rate || "")
    if (raw === "") return root.powerText
    var watts = Math.abs(parseFloat(raw))
    var atLimit = root.batteryInfo.state === "holding" || root.batteryInfo.state === "fully-charged"
    if (atLimit || !isFinite(watts) || watts < 0.05) return "0 W"
    return Commons.I18n.formatNumber(watts, 1) + " W"
  }
  // The battery's flow in watts: consumption on battery, charge input on AC.
  // A full battery or a charge threshold (80%, 100%, as configured) means no
  // flow, even if UPower reports a trickle, so that reads as 0 W.
  readonly property string powerText: {
    var device = UPower.displayDevice
    if (!(device && device.isPresent)) return ""
    var watts = Math.abs(Number(device.changeRate) || 0)
    var atLimit = device.state === UPowerDeviceState.FullyCharged
      || device.state === UPowerDeviceState.PendingCharge
      || device.state === UPowerDeviceState.Empty
      || (!UPower.onBattery && root.batteryFraction >= 0.995)
    if (atLimit || !isFinite(watts) || watts < 0.05) return "0 W"
    return Commons.I18n.formatNumber(watts, 1) + " W"
  }
  readonly property string barLabel: {
    if (root.vertical) return ""
    var parts = []
    if (root.showPercentage && root.batteryPercentText !== "") parts.push(root.batteryPercentText)
    if (root.showWatts && root.powerText !== "") parts.push(root.powerText)
    return parts.join(" ")
  }
  readonly property var chargingIcons: ["󰢜", "󰂆", "󰂇", "󰂈", "󰢝", "󰂉", "󰢞", "󰂊", "󰂋", "󰂅"]
  readonly property var batteryIcons: ["󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹"]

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

  function applyBatteryInfo(raw) {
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
    if (Object.keys(next).length > 0) root.batteryInfo = next
  }

  function syncFromService() {
    var name = root.profileName(PowerProfiles.profile)
    if (name !== "") root.activeProfile = name
  }

  // Persist a display option in shell.json and apply it here at once, as the
  // clock's format switch does. Both booleans go into every write so a second
  // toggle moments later cannot drop the first one.
  function toggleSetting(name) {
    if (name !== "showPercentage" && name !== "showWatts") return
    var next = {
      showPercentage: root.displayOptions.showPercentage === true,
      showWatts: root.displayOptions.showWatts === true
    }
    next[name] = !next[name]
    root.displayOptions = next

    var entry = { id: root.moduleName }
    for (var key in root.settings) {
      if (key !== "id") entry[key] = root.settings[key]
    }
    entry.showPercentage = next.showPercentage
    entry.showWatts = next.showWatts
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function openTab(tab) {
    if (!root.available && !root.previewMode) return
    root.currentTab = tab
    root.opened = true
    root.switchFailed = false
    root.refreshProfile()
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
    root.close()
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
    if (!root.available) {
      root.refreshProfile()
      return
    }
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
  }

  Connections {
    target: PowerProfiles
    function onProfileChanged() {
      root.syncFromService()
      if (!root.available) root.refreshProfile()
    }
  }

  visible: root.previewMode || root.available
  implicitWidth: visible ? button.implicitWidth : 0
  implicitHeight: visible ? button.implicitHeight : 0

  Accessible.role: Accessible.Button
  Accessible.name: root.tooltipText
  Accessible.onPressAction: root.toggle()

  ShellIpc {
    target: "kostya.tlp-power"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function cycle(): void { root.cycleStep(1) }
    function refresh(): void { root.broadcast("refreshProfile") }
    function showOverview(): void { root.openTab("overview") }
    function showSettings(): void { root.openTab("settings") }
    function togglePercentage(): void { root.toggleSetting("showPercentage") }
    function toggleWatts(): void { root.toggleSetting("showWatts") }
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

  // Only polls while the Overview is on screen; the settings tab and a closed
  // popup leave it idle.
  Timer {
    id: batteryTimer
    interval: 2000
    repeat: true
    triggeredOnStart: true
    running: root.opened && root.currentTab === "overview"
    onTriggered: root.refreshBatteryInfo()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.profileIcon(root.shownProfile)
    labelText: root.barLabel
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

  PopupCard {
    id: card
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    contentWidth: card.fittedContentWidth(Style.space(288))
    contentHeight: card.fittedContentHeight(contentColumn.implicitHeight)

    Column {
      id: contentColumn
      width: parent.width
      spacing: Style.space(10)

      ButtonGroup {
        id: tabs
        options: [
          { value: "overview", label: strings.t("tlp.tab.overview") },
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
                enabled: !root.switching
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
          visible: root.switchFailed
          textFormat: Text.PlainText
          text: strings.t("tlp.switchFailed")
          color: Commons.Color.urgent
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
      text: stat.value
      color: stat.valueColor
      font.family: stat.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
    }
  }
}
