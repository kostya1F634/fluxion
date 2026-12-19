# Fluxion backend

The Advanced tab needs a small root-owned helper for what an unprivileged
desktop process cannot do: write the logind idle/lid drop-ins, install the
power-supply udev hook, persist the hardware battery charge limit, and toggle
CPU Turbo Boost. The `boost` helper has its own polkit action that allows an
active local session to switch Turbo Boost without an authentication prompt.

The scripts here are adapted from
[Omarchy Power Manager](https://github.com/onlyVishesh/omarchy-power-manager)
by OnlyVishesh, used under the MIT license. The original copyright notice is
preserved in the plugin's LICENSE file and in the script headers.

## Install

Run once, from the plugin folder:

```bash
sudo ~/.config/omarchy/plugins/io.github.kostya1f634.fluxion/backend/install.sh
```

The installer also removes the backend and udev/logind overrides left by the
old Omarchy Power Manager plugin and by the pre-rename `kostya.tlp-power`
backend. The settings are kept in `~/.config/fluxion.json`.

## Disable without removing

Advanced > Plugin backend removes our udev/logind/sleep overrides through the
same polkit action, so the system uses its default behavior. The helper stays
installed so the switch can be turned back on.

## Uninstall

```bash
sudo ~/.config/omarchy/plugins/io.github.kostya1f634.fluxion/backend/install.sh --uninstall
```

The script restores TLP's ownership of the platform profile and CPU boost,
removes the hooks, policy, and installed helpers, and also cleans up the old
pre-rename backend files. The user config and `/etc/tlp.conf.before-fluxion`
are kept.
