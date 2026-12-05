#!/usr/bin/env bash
# Save the current selected robot's occupancy map in ~/maps.
set -euo pipefail

usage() {
    printf '%s\n'       'Usage: ros2 run jmu_tb4_cs354 save_map [map_name]'       'Uses ROBOT_NAMESPACE and saves .yaml/.pgm files under ~/maps.'       'Without a name, generates a timestamped name. Never overwrites an existing map.'
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then usage; exit 0; fi
if (( $# > 1 )); then usage >&2; exit 2; fi
ns=${ROBOT_NAMESPACE:-}
ns=${ns#/}
ns=${ns%/}
if [[ ! $ns =~ ^[a-zA-Z_][a-zA-Z0-9_]*(/[a-zA-Z_][a-zA-Z0-9_]*)*$ ]]; then
    printf '%s\n' 'ROBOT_NAMESPACE is missing or invalid. Select your robot first.' >&2
    exit 2
fi
name=${1:-map_${ns//\//_}_$(date +%Y%m%d_%H%M%S)}
if [[ ! $name =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]]; then
    printf '%s\n' 'Supply a map basename, not a directory or filename extension.' >&2
    exit 2
fi
if [[ $name == *.yaml || $name == *.pgm || $name == *.png || $name == *.bmp ]]; then
    printf '%s\n' 'Do not include a map filename extension.' >&2
    exit 2
fi
mkdir -p "$HOME/maps"
base="$HOME/maps/$name"
for ext in yaml pgm png bmp; do
    if [[ -e "$base.$ext" || -L "$base.$ext" ]]; then
        printf 'Refusing to overwrite %s. Choose another map name.\n' "$base.$ext" >&2
        exit 1
    fi
done
printf 'Saving /%s/map to %s\n' "$ns" "$base"
exec ros2 run nav2_map_server map_saver_cli -t "/$ns/map" -f "$base" \
    --ros-args -p map_subscribe_transient_local:=true
