#!/bin/sh
# Read-only telemetry for the Fluxion widget: CPU/GPU temperatures and
# frequencies, the AMD platform profile (the GPU power modes), and CPU boost.
# Called once at startup for the capability checks and while the popup is open.

# CPU vendor, used to gate the AMD platform profile controls.
# `stats.sh status` is the lightweight live state for the bar's GPU/Turbo
# icons; it exits before the heavier telemetry below.
if [ "${1:-}" = "status" ]; then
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
  exit 0
fi

vendor=$(awk -F': ' '/^vendor_id/ { print $2; exit }' /proc/cpuinfo)
[ -n "$vendor" ] && printf 'cpu_vendor\t%s\n' "$vendor"

# Mean current core frequency, in kHz.
freq_sum=0
freq_count=0
for file in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq; do
  [ -r "$file" ] || continue
  value=$(cat "$file" 2>/dev/null) || continue
  case $value in ''|*[!0-9]*) continue ;; esac
  freq_sum=$((freq_sum + value))
  freq_count=$((freq_count + 1))
done
[ "$freq_count" -gt 0 ] && printf 'cpu_freq_khz\t%d\n' $((freq_sum / freq_count))

# Temperatures and frequencies by driver name; hwmon numbering is not stable.
cpu_temp=""
acpi_temp=""
for hwmon in /sys/class/hwmon/hwmon*; do
  [ -r "$hwmon/name" ] || continue
  name=$(cat "$hwmon/name" 2>/dev/null)
  case $name in
    k10temp|coretemp)
      [ -r "$hwmon/temp1_input" ] && cpu_temp=$(cat "$hwmon/temp1_input" 2>/dev/null)
      ;;
    acpitz)
      [ -r "$hwmon/temp1_input" ] && acpi_temp=$(cat "$hwmon/temp1_input" 2>/dev/null)
      ;;
    amdgpu)
      [ -r "$hwmon/temp1_input" ] && printf 'gpu_temp_mc\t%s\n' "$(cat "$hwmon/temp1_input" 2>/dev/null)"
      [ -r "$hwmon/freq1_input" ] && printf 'gpu_freq_hz\t%s\n' "$(cat "$hwmon/freq1_input" 2>/dev/null)"
      ;;
  esac
done
[ -z "$cpu_temp" ] && cpu_temp=$acpi_temp
[ -n "$cpu_temp" ] && printf 'cpu_temp_mc\t%s\n' "$cpu_temp"

# Fan speeds. ASUS hwmon labels the two fans; fall back to fan1/fan2 when the
# driver exposes no labels. acpi_fan duplicates the CPU fan, so ignore it.
cpu_fan=""
gpu_fan=""
asus_hwmon=""
for hwmon in /sys/class/hwmon/hwmon*; do
  [ -r "$hwmon/name" ] || continue
  if [ "$(cat "$hwmon/name" 2>/dev/null)" = "asus" ]; then
    asus_hwmon=$hwmon
    break
  fi
done
if [ -n "$asus_hwmon" ]; then
  for input in "$asus_hwmon"/fan*_input; do
    [ -r "$input" ] || continue
    label=$(cat "${input%_input}_label" 2>/dev/null || true)
    value=$(cat "$input" 2>/dev/null || true)
    case $label in
      cpu_fan) cpu_fan=$value ;;
      gpu_fan) gpu_fan=$value ;;
    esac
  done
  if [ -z "$cpu_fan" ] && [ -r "$asus_hwmon/fan1_input" ]; then
    cpu_fan=$(cat "$asus_hwmon/fan1_input" 2>/dev/null || true)
  fi
  if [ -z "$gpu_fan" ] && [ -r "$asus_hwmon/fan2_input" ]; then
    gpu_fan=$(cat "$asus_hwmon/fan2_input" 2>/dev/null || true)
  fi
fi
[ -n "$cpu_fan" ] && printf 'cpu_fan_rpm\t%s\n' "$cpu_fan"
[ -n "$gpu_fan" ] && printf 'gpu_fan_rpm\t%s\n' "$gpu_fan"

# Battery charge-limit interface, for the Advanced tab.
for battery in /sys/class/power_supply/BAT*; do
  [ -d "$battery" ] || continue
  printf 'battery_path\t%s\n' "$battery"
  if [ -r "$battery/charge_control_end_threshold" ]; then
    printf 'battery_limit_supported\t1\n'
    printf 'battery_limit\t%s\n' "$(cat "$battery/charge_control_end_threshold" 2>/dev/null)"
  else
    printf 'battery_limit_supported\t0\n'
  fi
  break
done

# CPU boost: intel_pstate inverts the flag; cpufreq/boost (AMD) does not.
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

# ASUS platform profile: quiet, balanced, performance. The kernel file is the
# source of truth; asusctl applies it without root through asusd.
if [ -r /sys/firmware/acpi/platform_profile ]; then
  printf 'platform_profile\t%s\n' "$(cat /sys/firmware/acpi/platform_profile 2>/dev/null)"
fi
if [ -r /sys/firmware/acpi/platform_profile_choices ]; then
  printf 'platform_choices\t%s\n' "$(cat /sys/firmware/acpi/platform_profile_choices 2>/dev/null)"
fi
if command -v asusctl >/dev/null 2>&1; then
  printf 'asusctl_available\t1\n'
else
  printf 'asusctl_available\t0\n'
fi

# Model and hibernation readiness, for the Diag tab.
model=$(awk -F': ' '/^model name/ { print $2; exit }' /proc/cpuinfo)
[ -n "$model" ] && printf 'cpu_model\t%s\n' "$model"

mem_kb=$(awk '/MemTotal/ { print $2; exit }' /proc/meminfo 2>/dev/null)
swap_kb=$(awk 'NR > 1 && $1 !~ /zram/ { sum += $3 } END { printf "%d", sum + 0 }' /proc/swaps 2>/dev/null)
swap_all_kb=$(awk 'NR > 1 { sum += $3 } END { printf "%d", sum + 0 }' /proc/swaps 2>/dev/null)
[ -n "$mem_kb" ] && printf 'mem_total_kb\t%s\n' "$mem_kb"
printf 'swap_total_kb\t%s\n' "${swap_kb:-0}"
printf 'swap_all_kb\t%s\n' "${swap_all_kb:-0}"
if [ "${swap_kb:-0}" -ge "${mem_kb:-0}" ] && [ "${mem_kb:-0}" -gt 0 ]; then
  printf 'hibernate_swap_ok\t1\n'
else
  printf 'hibernate_swap_ok\t0\n'
fi
if grep -qw disk /sys/power/state 2>/dev/null; then
  printf 'hibernate_state\t1\n'
else
  printf 'hibernate_state\t0\n'
fi
if grep -q 'resume=' /proc/cmdline 2>/dev/null; then
  printf 'hibernate_resume\t1\n'
else
  printf 'hibernate_resume\t0\n'
fi
if grep -Eq '^HOOKS=.*(systemd|resume)' /etc/mkinitcpio.conf 2>/dev/null; then
  printf 'hibernate_initramfs\t1\n'
else
  printf 'hibernate_initramfs\t0\n'
fi
if [ -e /usr/lib/systemd/system/systemd-hibernate.service ]; then
  printf 'hibernate_service\t1\n'
else
  printf 'hibernate_service\t0\n'
fi
if [ -r /sys/kernel/security/lockdown ]; then
  printf 'lockdown\t%s\n' "$(cat /sys/kernel/security/lockdown 2>/dev/null)"
fi
