#!/bin/bash
# Removes the TLP Power Mode backend. The user config is kept.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "This script must be run as root (pkexec or sudo)." >&2
  exit 1
fi

rm -f /etc/udev/rules.d/90-kostya-tlp-power.rules \
  /usr/share/polkit-1/actions/io.github.kostya.tlp-power.policy \
  /etc/systemd/logind.conf.d/90-kostya-tlp-power.conf \
  /etc/systemd/sleep.conf.d/90-kostya-tlp-power.conf \
  /etc/tmpfiles.d/kostya-tlp-power-battery-limiter.conf
rm -rf /usr/local/libexec/kostya-tlp-power
command -v udevadm >/dev/null 2>&1 && udevadm control --reload-rules 2>/dev/null || true
systemctl kill -s HUP systemd-logind >/dev/null 2>&1 || true
echo "Removed the TLP Power Mode backend."
