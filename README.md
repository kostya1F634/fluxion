# Fluxion

Plugin ID: `io.github.kostya1f634.fluxion`.

![Fluxion](preview.png?v=2)

Fluxion is an Omarchy bar widget for [TLP](https://linrunner.de/tlp/) power
profiles, battery monitoring, AMD GPU power modes, and CPU/GPU sensors.

The bar shows the TLP profile icon, the GPU mode icon, the Turbo Boost icon,
and optionally the watt and battery labels. The default order is **TLP mode,
GPU mode, Turbo Boost, watts, charge**; the Settings tab can reorder and hide
the icons and labels. Left click opens the popup; right click or the scroll wheel
steps TLP profiles. Changes made elsewhere (for example `tlpctl performance`)
update the widget immediately over D-Bus.

## Tabs

- **Overview** — a row of saved profile icons above the TLP modes, then the GPU mode row and the
  Turbo Boost switch, then the battery readings, and the screen and keyboard
  backlight sliders.
- **GPU** — the AMD platform profile switch (quiet, balanced, performance) and
  the GPU temperature, frequency, and fan speed.
- **CPU** — the Turbo Boost switch and the CPU temperature, mean frequency, and
  fan speed.
- **Profile** — create named presets for the CPU power mode, GPU platform
  profile, Turbo Boost, screen brightness, and keyboard backlight. Choose a
  bar icon, save the preset, then click its name to apply it. The chosen icon
  replaces the TLP, GPU, and Turbo icons while the applied settings are active.
  You can turn off this replacement under **Settings → Bar display**.
- **Advanced** — automatic management, battery protection with a charge cut-off,
  sleep after inactivity for AC / Battery High / Battery Low, and lid actions.
- **Diag.** — hibernation readiness (S4 state, swap, resume argument, initramfs
  hook, hibernate service) and the TLP/GPU/CPU system summary.
- **Settings** — the two optional bar labels.

The tab row scrolls horizontally when the localized labels do not fit; the
wheel, a drag, or the thin scrollbar moves it, and the active tab is brought
into view.

### Bar orientation

Fluxion reads the host bar's `vertical` and `position` automatically. On a
horizontal bar it lays the icons and labels out in a row; on a vertical bar it
stacks the elements in one column and rotates the watt and charge text 90° so
it runs along the bar. The popup opens on the opposite side of the bar and is
clamped to the screen. No orientation setting is needed: moving the bar between
top, bottom, left, and right is detected by Omarchy and applied on the next
layout pass.

### GPU modes

The GPU row drives the ASUS/AMD platform profile through `asusctl` (quiet,
balanced, performance). It is enabled only when all checks pass:

- the CPU vendor is `AuthenticAMD`;
- `asusctl` is installed;
- `/sys/firmware/acpi/platform_profile` offers all three choices.

Otherwise the row is dimmed, not clickable, and a note explains why.

In separate mode, Fluxion saves the last successful GPU choice and restores
it when the widget loads after login or when another power manager changes the
platform profile. Choose a GPU mode once to enable this behavior. Selecting
TLP ownership suspends restoration until separate mode is enabled again.

### CPU Turbo Boost

The switch reads `/sys/devices/system/cpu/cpufreq/boost` (or Intel's
`intel_pstate/no_turbo`). With the backend helpers installed, changes go through
`/usr/local/libexec/fluxion/boost` and its polkit action allows an active local
session without a password prompt, so the popup stays open. Without the backend,
the fallback uses `pkexec` and may ask for authentication; a dismissed prompt
leaves the state unchanged and shows an error. The switch is disabled when the
CPU exposes neither interface.

The manual Turbo Boost switch applies to the current boot. Saved presets can
include a Turbo Boost value, which is applied when you select the preset.

### Saved profiles

Open **Profile → New profile** to choose the settings and a bar icon. The
editor starts with the live settings. Brightness is a percentage and keyboard
backlight uses the hardware's levels. Each has a separate switch in the
editor. Turn a switch off to keep that brightness at its current level when
applying the preset. The active profile icon stays visible when either
brightness changes. Use the gear on a preset card to edit or delete it.
Applying presets requires separate GPU and Turbo control.

The list shows presets from lowest to highest performance. It compares the
CPU power mode first, then the GPU profile, then whether Turbo Boost is enabled.

Fluxion applies the CPU power mode first, then Turbo Boost, both backlights,
and the GPU platform profile. If a command fails, the tab shows which setting
failed. After a new login, select the preset again to apply the full set.
Automatic TLP and brightness rules can still change the live settings.

### Battery checks

TLP itself is checked at startup: if `tlpctl get` fails, the TLP row is dimmed
and not clickable while the GPU, CPU, and battery tabs keep working. The bar
icon stays in place and the tooltip says TLP is unavailable.

### Battery protection (Advanced)

The Advanced tab has its own **Prevent battery degradation** switch, separate
from the automatic/sleep settings. Toggling it applies the hardware charge limit
immediately through the privileged helper: on uses 80%, off uses 100%. The
**Charge cut-off (%)** field changes the pending value and **Apply battery
limit** writes it. The switch is disabled when the battery does not support a
charge limit. Authentication may be requested.

### Automatic management

Advanced mirrors Omarchy Power Manager's Advanced tab, but uses its own config
(`~/.config/fluxion.json`) and backend
(`/usr/local/libexec/fluxion/`). **Enable automatic management** means:
after Apply, the TLP profile and brightness follow the AC / Battery High /
Battery Low state. It does not touch sleep or lid behavior. The switch can be
changed while the backend is off; Apply saves it, and it takes effect when the
backend is turned on.

- On AC, it uses `profiles.ac`; on battery it uses `profiles.batteryHigh` above
  `batteryThreshold` and `profiles.batteryLow` at or below it. The chosen
  profile is applied to TLP through `tlpctl`.
- Brightness follows the configured values when auto brightness is enabled.
- The bundled udev rule reacts to power-supply changes; the shell reacts to
  UPower state changes.

### Sleep management

**Manage sleep, idle and lid** is a separate switch and is **off by default**.
When off, the plugin leaves the system's sleep and lid behavior alone. When on
and applied, it writes the logind idle/lid actions, the sleep/hibernate delay,
and syncs Omarchy's idle timers from the values in the three sleep sections and
the lid section. Turning it off and applying removes our logind/sleep drop-ins
and returns the system to its defaults.

### Plugin backend

The top of Advanced has **Plugin backend**. Turning it off runs the privileged
helper with `--disable`, which removes our udev rule and the logind idle/lid and
sleep drop-ins, then reloads udev/logind. The system then uses its default
behavior; TLP, GPU, CPU and battery controls keep working manually. Turning it
back on reinstalls the hooks and applies the saved Advanced settings. Both
directions ask for authentication.

The backend switch only installs or removes the hooks. Advanced settings stay
editable while it is off: Apply writes the config without authentication, and
the saved values take effect when the backend is turned back on. Turning the
switch off keeps the helpers and the polkit policy installed so it can be turned
on again. To remove the backend completely, use `backend/install.sh --uninstall` (see
Uninstall).

The backend is installed by `backend/install.sh` (see Install below). It is
independent of the old Omarchy Power Manager plugin; the installer also removes
the backend and udev/logind files left by that plugin.

### GPU and Turbo ownership

TLP applies its own `PLATFORM_PROFILE_ON_*` and `CPU_BOOST_ON_*` values on every
profile switch. Those values are why a manually selected GPU mode or Turbo
Boost used to snap back after a while. **Advanced → GPU and Turbo follow the
TLP profile** chooses who owns them:

- **Off (separate, default):** `backend/tlp-ownership` empties those six values
  in `/etc/tlp.conf`, so TLP leaves the platform profile and CPU boost alone.
  Fluxion restores the saved GPU choice in the desktop session.
- **On (automatic):** the helper restores TLP's original values from
  `/etc/tlp.conf.before-fluxion` (or the stock defaults when there is
  no backup) and runs `tlp start`. A TLP profile switch then applies TLP's own
  GPU mode and Turbo Boost again. The manual GPU and Turbo controls become
  read-only while this is on.

The installer and the applier both call the helper with the configured mode, so
the choice survives reinstalls and backend toggles. Disabling the plugin
backend leaves the current ownership mode in place, because the manual GPU and
Turbo controls remain available. To return completely to TLP's own handling,
turn the setting off, restore the backup over `/etc/tlp.conf`, and run
`tlp start`.

### Diag.

The Diag. tab checks the pieces hibernation needs and shows whether the system
is ready: S4 in `/sys/power/state`, swap at least as large as RAM, the
`resume=` kernel argument, an initramfs resume hook, and the hibernate service.
It also lists the active TLP and GPU modes, CPU boost, kernel lockdown, and the
platform choices. When S4 is missing it names the reason: kernel lockdown (as
with Secure Boot) is reported separately from a genuine kernel/ACPI limitation.

## Overview and battery

The Overview shows the battery charge, its current flow in watts, the battery
size, its health, and the time left at the current draw (time to full while
charging). The time estimate uses the battery's actual capacity, so health is
included, and it disappears when a charge threshold or a full battery stops the
flow. The TLP icon follows the active profile: green for power-saver, the theme
accent for balanced, and red for performance.

At the bottom of Overview, two sliders control the internal display backlight
and the keyboard backlight. They read the current values from sysfs and write
through `brightnessctl`, so the hardware brightness keys and the popup stay in
sync. The keyboard slider uses the device's real levels (for example 0–3) and
shows the equivalent percentage; a control is hidden when the hardware exposes
no such device. The settings tab toggles two independent bar labels:

- **Battery percentage** — `79%` beside the TLP icon.
- **Power draw** — `−7.4 W` while discharging and `+15.2 W` while charging,
  `0 W` at a full battery or at the configured charge threshold (80%, 100%).
- **GPU mode icon** — a fan for quiet, a graphics card for balanced, and a
  rocket for performance, coloured green, accent, and red by the mode; left
  click opens GPU.
- **Turbo Boost icon** — a lightning bolt when boost is on, a crossed bolt when
  off; left click opens CPU.

The GPU and Turbo icons are on by default and can be switched off under Settings
→ Bar display. They are hidden when the hardware exposes no GPU modes or boost
control. The Settings tab also reorders all five elements.

Both read live and also appear in the Overview tab whether the bar labels are
on or not. The percentage comes from UPower; the watt label uses the
instantaneous sysfs rate while it is shown, with UPower as its fallback, so it
does not trail a charge by a minute. In a vertical bar the icon stays compact
and the watt and charge labels rotate 90° and stack below it.

The Settings tab also sets the refresh interval for the battery and CPU/GPU
readings: **0.1, 0.2, 0.5, 1, 2, 5, or 10 seconds**, 2 s by default. Shorter
intervals are more responsive and read the hardware more often; 0.1 s is very
frequent. The setting is stored as `sensorInterval` in shell.json.

The **Bar order** section moves the five bar elements with the arrow buttons:
TLP mode, GPU mode, Turbo Boost, watts, and charge. The order is stored as
`barOrder` in shell.json, for example
`["icon", "gpu", "turbo", "watts", "percentage"]`.

## Colour

The battery icon in the Overview, the battery heading, the charge bar, and the
charge and power values follow the battery state: the theme accent while
charging, full, or holding at the configured limit; the normal text colour on
battery above 40%; the theme warning colour down to 20%, an amber mix down to
10%, and the urgent colour at 10% or below. If a theme's warning or urgent is
nearly as grey as its foreground, its saturation is raised to 0.55 so the level
stays visible while keeping the theme's hue.

The TLP profile and GPU mode indicators use their own colours: green for
power-saver and quiet, the theme accent for balanced, and red for performance.
The green keeps the accent's lightness and a readable saturation, so it sits in
the theme rather than being a fixed swatch. The same colours mark the mode
choices in the Overview and GPU tabs.

Settings are stored in the widget's `shell.json` entry, so they can also be set
from a terminal:

```bash
omarchy bar set io.github.kostya1f634.fluxion showPercentage true
omarchy bar set io.github.kostya1f634.fluxion showWatts true
```

## Requirements

- TLP 1.11 or newer with `tlp-pd` running for the profile row.
- `asusctl` with an AMD/ASUS platform profile for the GPU modes.
- UPower for the battery readings (installed with Omarchy).
- `brightnessctl` for the Overview screen and keyboard backlight sliders.
- `jq` for the backend configuration and state helpers.
- Git for cloning the repository and updating it with `git pull`.
- The plugin backend at `/usr/local/libexec/fluxion/` for Advanced and
  its automatic idle/lid management; `backend/install.sh` installs it.
- `pkexec` for changing CPU Turbo Boost, applying Advanced, the battery limit,
  and turning the plugin backend on or off.
- No extra packages beyond the Omarchy defaults.

## Usage

- **Left click** — open Profile from the active preset icon, or Overview
  from the TLP icon, power draw or battery percentage.
- **Right click** — switch to the next TLP profile.
- **Scroll** — step through the TLP profiles.
- **IPC** — `omarchy-shell io.github.kostya1f634.fluxion toggle|cycle|refresh|showOverview|showGpu|showCpu|showPresets|showAdvanced|showDiag|showSettings|gpuQuiet|gpuBalanced|gpuPerformance|toggleBoost|toggleChargeLimit|toggleBackend|togglePercentage|toggleWatts|toggleGpuIcon|toggleTurboIcon|sensorInterval <seconds>|setBarOrder <icon,gpu,turbo,watts,percentage>`.

The TLP profile shown in the Overview comes from `tlp-pd`. The Profile tab
stores named presets and the last manual GPU choice in `~/.config/fluxion.json`.

## Install

Fluxion is not listed in the Omarchy Marketplace yet. Install it from its
public GitHub repository into Omarchy's plugin directory. Omarchy only loads
local plugins from `~/.config/omarchy/plugins/<plugin-id>/`, and this plugin's
ID is `io.github.kostya1f634.fluxion`.

Clone the repository:

```bash
mkdir -p ~/.config/omarchy/plugins
git clone https://github.com/kostya1F634/fluxion.git \
  ~/.config/omarchy/plugins/io.github.kostya1f634.fluxion
```

If that directory already exists, update it instead:

```bash
cd ~/.config/omarchy/plugins/io.github.kostya1f634.fluxion
git pull --ff-only
```

If you downloaded a ZIP instead, unpack it so that `manifest.json` is directly
inside `~/.config/omarchy/plugins/io.github.kostya1f634.fluxion/`; a Git clone
is preferred because later updates can use `git pull --ff-only`.

Rescan and enable the widget:

```bash
omarchy-shell shell rescanPlugins
omarchy plugin validate ~/.config/omarchy/plugins/io.github.kostya1f634.fluxion
omarchy plugin enable io.github.kostya1f634.fluxion --section right
```

The backend is optional and only needed for Advanced automatic management,
idle/lid rules, the hardware battery limit, and TLP-owned GPU/Turbo following.
Install it once as root (it also removes the old Power Manager backend):

```bash
sudo ~/.config/omarchy/plugins/io.github.kostya1f634.fluxion/backend/install.sh
```

Rerun this command after updating the plugin's backend files, so
`/usr/local/libexec/fluxion/` matches the widget (including the GPU and
Turbo ownership mode). If the widget backend is off, the installer only
refreshes the helpers and leaves the udev/logind hooks off.

If you are migrating from the old `kostya.tlp-power` id, this installer also
removes the old backend files. When `~/.config/fluxion.json` does not exist yet,
it fills it from the old `kostya-tlp-power.json` config.

If the TLP row is dimmed, check the daemon:

```bash
systemctl status tlp-pd
tlpctl get
```

If the GPU row is dimmed, check the platform profile and `asusctl`:

```bash
cat /sys/firmware/acpi/platform_profile_choices
asusctl profile get
```

## Switching modes

Changing the TLP profile, GPU mode, or CPU Turbo Boost does not close the open
popup; the active tab stays in place and the controls update as the switch
finishes. If an authentication prompt on a system without the backend helper
does take focus, the popup reopens after the action completes.

## Uninstall

### Remove the backend

Remove the root-owned backend first. The script removes the udev/logind/sleep
hooks, the polkit policy, the installed helpers, and leftover files from the old
Omarchy Power Manager and pre-rename `kostya.tlp-power` backends. It also hands
the platform profile and CPU boost back to TLP before removing the helper.

```bash
sudo ~/.config/omarchy/plugins/io.github.kostya1f634.fluxion/backend/install.sh --uninstall
```

The user config `~/.config/fluxion.json` and the TLP backup
`/etc/tlp.conf.before-fluxion` are kept.

### Remove the widget

```bash
omarchy plugin disable io.github.kostya1f634.fluxion
omarchy plugin remove io.github.kostya1f634.fluxion
```

Delete `~/.config/fluxion.json` manually if you also want to drop the saved
settings.

## License

MIT
