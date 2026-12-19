#!/bin/bash
# Root setup and removal for the Fluxion Advanced tab.
# Installs the helper scripts and polkit actions, removes the old Omarchy Power
# Manager backend if present, and applies the settings. `--uninstall` removes
# the Fluxion backend while keeping the user config.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "This script must be run as root (pkexec or sudo)." >&2
  exit 1
fi

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LIBEXEC="/usr/local/libexec/fluxion"
POLICY_DIR="/usr/share/polkit-1/actions"
UDEV_DIR="/etc/udev/rules.d"
LOGIND_DIR="/etc/systemd/logind.conf.d"
SLEEP_DIR="/etc/systemd/sleep.conf.d"
TMPFILES="/etc/tmpfiles.d/fluxion-battery-limiter.conf"

if [ "${1:-}" = "--uninstall" ] || [ "${1:-}" = "--remove" ]; then
  # Give the platform profile and CPU boost back to TLP before the helper that
  # knows how to restore them is removed.
  if [ -x "$LIBEXEC/tlp-ownership" ]; then
    "$LIBEXEC/tlp-ownership" --follow >/dev/null 2>&1 || true
  fi
  rm -f "$UDEV_DIR/90-fluxion.rules" \
    "$UDEV_DIR/90-kostya-tlp-power.rules" \
    "$POLICY_DIR/io.github.kostya1f634.fluxion.policy" \
    "$POLICY_DIR/io.github.kostya.fluxion.policy" \
    "$POLICY_DIR/io.github.kostya.tlp-power.policy" \
    "$LOGIND_DIR/90-fluxion.conf" \
    "$LOGIND_DIR/90-kostya-tlp-power.conf" \
    "$SLEEP_DIR/90-fluxion.conf" \
    "$SLEEP_DIR/90-kostya-tlp-power.conf" \
    "$TMPFILES" \
    "/etc/tmpfiles.d/kostya-tlp-power-battery-limiter.conf"
  rm -rf "$LIBEXEC" "/usr/local/libexec/kostya-tlp-power"
  command -v udevadm >/dev/null 2>&1 && udevadm control --reload-rules 2>/dev/null || true
  systemctl kill -s HUP systemd-logind >/dev/null 2>&1 || true
  echo "Removed the Fluxion backend."
  exit 0
fi

install -d -m 755 "$LIBEXEC"
install -m 755 "$HERE/apply" "$LIBEXEC/apply"
install -m 755 "$HERE/profile-switch" "$LIBEXEC/profile-switch"
install -m 755 "$HERE/limit" "$LIBEXEC/limit"
install -m 755 "$HERE/tlp-ownership" "$LIBEXEC/tlp-ownership"
install -m 755 "$HERE/boost" "$LIBEXEC/boost"
install -m 644 "$HERE/io.github.kostya1f634.fluxion.policy" "$POLICY_DIR/io.github.kostya1f634.fluxion.policy"

# Carry over the pre-rename TLP backup so follow mode can restore the same
# original TLP values after the rename.
if [ -f /etc/tlp.conf.before-kostya-tlp-power ] && [ ! -f /etc/tlp.conf.before-fluxion ]; then
  cp -a /etc/tlp.conf.before-kostya-tlp-power /etc/tlp.conf.before-fluxion
fi

# Remove the backend left by the old Omarchy Power Manager plugin and by the
# pre-rename Fluxion plugin.
rm -f "$UDEV_DIR/90-omarchy-power-manager.rules" \
  "$UDEV_DIR/90-kostya-tlp-power.rules" \
  "$POLICY_DIR/org.omarchy.plugins.power-manager.policy" \
  "$POLICY_DIR/io.github.kostya.tlp-power.policy" \
  "$POLICY_DIR/io.github.kostya.fluxion.policy" \
  "$LOGIND_DIR/90-power-manager.conf" \
  "$LOGIND_DIR/90-kostya-tlp-power.conf" \
  "$SLEEP_DIR/90-power-manager.conf" \
  "$SLEEP_DIR/90-kostya-tlp-power.conf" \
  "/etc/tmpfiles.d/battery-limiter.conf" \
  "/etc/tmpfiles.d/kostya-tlp-power-battery-limiter.conf"
rm -rf "/usr/local/libexec/omarchy-power-manager" "/usr/local/libexec/kostya-tlp-power"

# Find the invoking user's config.
uid="${PKEXEC_UID:-${SUDO_UID:-}}"
if [ -z "$uid" ]; then
  echo "Cannot determine the invoking user (PKEXEC_UID/SUDO_UID missing)." >&2
  exit 1
fi
user=$(id -nu "$uid")
home=$(getent passwd "$user" | cut -d: -f6)
config="$home/.config/fluxion.json"
old_fluxion_config="$home/.config/kostya-tlp-power.json"
old_config="$home/.config/onlyvishesh.power-manager.json"
if [ ! -f "$config" ]; then
  if [ -f "$old_fluxion_config" ]; then
    cp "$old_fluxion_config" "$config"
  elif [ -f "$old_config" ]; then
    cp "$old_config" "$config"
  else
    printf '{}\n' > "$config"
  fi
fi
chown "$user:" "$config"

# Keep the hardware charge limit across reboots in our own tmpfiles rule.
for battery in /sys/class/power_supply/BAT*; do
  [ -r "$battery/charge_control_end_threshold" ] || continue
  limit=$(cat "$battery/charge_control_end_threshold" 2>/dev/null || true)
  case $limit in ''|*[!0-9]*) break ;; esac
  if [ "$limit" -lt 100 ]; then
    printf 'w %s/charge_control_end_threshold - - - - %s\n' "$battery" "$limit" > "$TMPFILES"
  else
    rm -f "$TMPFILES"
  fi
  break
done

# Install our udev rule and apply the current state. apply also decides whether
# TLP or the widget owns the platform profile and CPU boost. Respect the
# widget's backend toggle: refreshing the helpers must not re-enable hooks the
# user has turned off.
shell_json="$home/.config/omarchy/shell.json"
backend_enabled=true
if [ -f "$shell_json" ]; then
  value=$(jq -r '[.. | objects | select(.id? == "io.github.kostya1f634.fluxion") | .backendEnabled] | first' "$shell_json" 2>/dev/null || true)
  [ "$value" = "false" ] && backend_enabled=false
fi
if [ "$backend_enabled" = true ]; then
  "$LIBEXEC/apply" "$config" >/dev/null
else
  echo "Widget backend is disabled; helpers refreshed without enabling the hooks."
fi
command -v udevadm >/dev/null 2>&1 && udevadm control --reload-rules 2>/dev/null || true
systemctl kill -s HUP systemd-logind >/dev/null 2>&1 || true

echo "Installed the Fluxion backend."
echo "Config: $config"
