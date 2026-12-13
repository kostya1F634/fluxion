#!/bin/bash
# Read and set the internal display backlight and the keyboard backlight.
# Status is read from sysfs (readable by the user); writes go through
# brightnessctl, which logind permits for the active session.
set -euo pipefail

action=${1:-status}

read_integer() {
  local path=$1 value
  [[ -r $path ]] || return 1
  IFS= read -r value < "$path" || return 1
  [[ $value =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$value"
}

find_screen() {
  local device="" path
  if command -v omarchy-hw-display >/dev/null 2>&1; then
    device=$(omarchy-hw-display 2>/dev/null || true)
  fi
  if [[ -n $device && -d /sys/class/backlight/$device ]]; then
    printf '%s\n' "$device"
    return 0
  fi
  for path in /sys/class/backlight/*; do
    [[ -d $path ]] || continue
    basename "$path"
    return 0
  done
  return 1
}

find_keyboard() {
  local path
  for path in /sys/class/leds/*kbd_backlight*; do
    [[ -d $path ]] || continue
    basename "$path"
    return 0
  done
  return 1
}

print_status() {
  local device max current percent
  if device=$(find_screen); then
    max=$(read_integer "/sys/class/backlight/$device/max_brightness" || printf '0')
    current=$(read_integer "/sys/class/backlight/$device/brightness" || printf '0')
    if [[ $max =~ ^[0-9]+$ ]] && (( max > 0 )); then
      percent=$(( (current * 100 + max / 2) / max ))
    else
      percent=0
    fi
    printf 'screen\t%s\t%s\t%s\t%s\n' "$device" "$percent" "$current" "$max"
  fi
  if device=$(find_keyboard); then
    max=$(read_integer "/sys/class/leds/$device/max_brightness" || printf '0')
    current=$(read_integer "/sys/class/leds/$device/brightness" || printf '0')
    if [[ $max =~ ^[0-9]+$ ]] && (( max > 0 )); then
      percent=$(( (current * 100 + max / 2) / max ))
    else
      percent=0
    fi
    printf 'kbd\t%s\t%s\t%s\t%s\n' "$device" "$percent" "$current" "$max"
  fi
}

set_screen() {
  local percent=${1:-} device
  [[ $percent =~ ^[0-9]+$ ]] || { echo "brightness: invalid screen percent" >&2; exit 2; }
  if (( percent < 1 )); then percent=1; fi
  if (( percent > 100 )); then percent=100; fi
  device=$(find_screen) || { echo "brightness: no screen backlight" >&2; exit 1; }
  brightnessctl -q -d "$device" set "${percent}%" >/dev/null
}

set_keyboard() {
  local level=${1:-} device max
  [[ $level =~ ^[0-9]+$ ]] || { echo "brightness: invalid keyboard level" >&2; exit 2; }
  device=$(find_keyboard) || { echo "brightness: no keyboard backlight" >&2; exit 1; }
  max=$(read_integer "/sys/class/leds/$device/max_brightness") || exit 1
  if (( level < 0 )); then level=0; fi
  if (( level > max )); then level=$max; fi
  brightnessctl -q -d "$device" set "$level" >/dev/null
}

case $action in
  status) print_status ;;
  set-screen) set_screen "${2:-}"; print_status ;;
  set-keyboard) set_keyboard "${2:-}"; print_status ;;
  *)
    echo "usage: brightness.sh status|set-screen PERCENT|set-keyboard LEVEL" >&2
    exit 2
    ;;
esac
