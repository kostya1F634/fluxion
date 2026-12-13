#!/bin/sh
# Current battery flow from sysfs, for the bar's watt label. UPower's energy
# rate can lag the charge by a minute; this stays live while the label is on.

battery=""
for candidate in /sys/class/power_supply/BAT*; do
  [ -r "$candidate/status" ] || continue
  battery=$candidate
  break
done
[ -n "$battery" ] || exit 0

status=$(cat "$battery/status" 2>/dev/null)
rate=""
if [ -r "$battery/power_now" ]; then
  microwatts=$(cat "$battery/power_now" 2>/dev/null)
  case $microwatts in ''|*[!0-9-]*) microwatts="" ;; esac
  [ -n "$microwatts" ] && rate=$(awk -v uw="$microwatts" 'BEGIN { if (uw < 0) uw = -uw; printf "%.2f", uw / 1000000 }')
fi
if [ -z "$rate" ] && [ -r "$battery/current_now" ] && [ -r "$battery/voltage_now" ]; then
  microamps=$(cat "$battery/current_now" 2>/dev/null)
  microvolts=$(cat "$battery/voltage_now" 2>/dev/null)
  case $microamps in ''|*[!0-9-]*) microamps="" ;; esac
  case $microvolts in ''|*[!0-9-]*) microvolts="" ;; esac
  [ -n "$microamps" ] && [ -n "$microvolts" ] \
    && rate=$(awk -v ua="$microamps" -v uv="$microvolts" 'BEGIN {
      if (ua < 0) ua = -ua
      if (uv < 0) uv = -uv
      printf "%.2f", ua * uv / 1000000000000
    }')
fi
[ -n "$rate" ] || exit 0

printf 'battery_status\t%s\n' "$status"
printf 'battery_rate_w\t%s\n' "$rate"
