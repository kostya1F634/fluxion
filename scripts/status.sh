#!/bin/sh
# Lightweight live state for the bar's GPU and Turbo Boost icons. The full
# telemetry script runs while the popup is open; this one keeps the two icons
# current when the popup is closed.

if [ -r /sys/firmware/acpi/platform_profile ]; then
  printf 'platform_profile\t%s\n' "$(cat /sys/firmware/acpi/platform_profile 2>/dev/null)"
fi
if [ -r /sys/firmware/acpi/platform_profile_choices ]; then
  printf 'platform_choices\t%s\n' "$(cat /sys/firmware/acpi/platform_profile_choices 2>/dev/null)"
fi
if [ -r /sys/devices/system/cpu/intel_pstate/no_turbo ]; then
  printf 'boost_backend\tintel\n'
  if [ "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null)" = 1 ]; then
    printf 'boost_enabled\t0\n'
  else
    printf 'boost_enabled\t1\n'
  fi
elif [ -r /sys/devices/system/cpu/cpufreq/boost ]; then
  printf 'boost_backend\tcpufreq\n'
  printf 'boost_enabled\t%s\n' "$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null)"
fi
if command -v asusctl >/dev/null 2>&1; then
  printf 'asusctl_available\t1\n'
else
  printf 'asusctl_available\t0\n'
fi
