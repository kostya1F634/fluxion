# TLP Power Mode

An Omarchy bar widget for switching [TLP](https://linrunner.de/tlp/) power
profiles: **power saver**, **balanced**, and **performance**.

The icon shows the active profile. Left click opens the popup on the
**Overview** tab, with the profile switch at the top and the battery readings
below, plus a **Settings** tab for what the bar shows. Right click or the
scroll wheel steps to the next profile without opening the popup. Changes made
elsewhere (for example `tlpctl performance` in a terminal) update the widget
immediately over D-Bus.

## Overview and settings

The Overview tab puts the profile switch in a row at the top, then the battery
charge, its current flow in watts, the battery size, its health, and the time
left at the current draw (time to full while charging). The time estimate is
computed from the battery's actual capacity, so health is included, and it
disappears when a charge threshold or a full battery stops the flow. The
Settings tab adds two independent bar labels:

- **Battery percentage** — `79%` beside the TLP icon.
- **Power draw** — `7.4 W` while discharging and `15.2 W` while charging,
  `0 W` at a full battery or at the configured charge threshold (80%, 100%).

Both read live from UPower and also appear in the Overview tab whether the bar
labels are on or not. In a vertical bar the icon stays compact and the labels
are hidden.

## Colour

The bar icon, the battery heading, the charge bar, and the charge and power
values follow the battery state: the theme accent while charging, full, or
holding at the configured limit; the normal text colour on battery above 40%;
the theme warning colour down to 20%, an amber mix down to 10%, and the urgent
colour at 10% or below. The bar icon shows this colour even with both labels
turned off.

Settings are stored in the widget's `shell.json` entry, so they can also be set
from a terminal:

```bash
omarchy bar set kostya.tlp-power showPercentage true
omarchy bar set kostya.tlp-power showWatts true
```

## Requirements

- TLP 1.11 or newer with `tlp-pd` running. Switching uses `tlpctl`, which talks
  to the daemon, so it needs neither root nor a terminal.
- UPower for the battery readings (installed with Omarchy).
- No extra packages.

## Usage

- **Left click** — open the Overview and Settings popup.
- **Right click** — switch to the next profile.
- **Scroll** — step through the profiles.
- **IPC** — `omarchy-shell kostya.tlp-power toggle|cycle|refresh|showOverview|showSettings|togglePercentage|toggleWatts`.

The active profile is TLP's own, chosen by `tlp-pd`; the widget keeps no
separate profile setting.

## Install

```bash
omarchy plugin validate ~/.config/omarchy/plugins/kostya.tlp-power
omarchy plugin enable kostya.tlp-power --section right
```

If the widget is invisible, TLP is not installed or `tlp-pd` is not running:

```bash
systemctl status tlp-pd
tlpctl get
```

## Uninstall

```bash
omarchy plugin disable kostya.tlp-power
omarchy plugin remove kostya.tlp-power
```

## License

MIT
