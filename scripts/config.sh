#!/bin/bash
# Merge a widget update with the latest settings and publish it atomically.
set -euo pipefail
umask 077

config="$HOME/.config/fluxion.json"
[[ $# == 3 ]] || exit 2
patch=$1
defaults=$2
expected=$3
exec 9>"$config.lock"
flock -x 9

temporary=$(mktemp "$config.XXXXXX")
trap 'rm -f -- "$temporary"' EXIT
source=/dev/null
if [[ -e $config ]]; then source=$config; fi
jq -es --argjson patch "$patch" --argjson defaults "$defaults" --argjson expected "$expected" '
  (if length == 0 then {} elif length == 1 then .[0] else error("invalid config") end)
  | if type == "object" then $defaults * . else error("invalid config") end
  | if ($expected | has("savedPresets") | not) or .savedPresets == $expected.savedPresets then . + $patch
    else error("profiles changed since they were opened") end
' "$source" > "$temporary"
mv -f -- "$temporary" "$config"
