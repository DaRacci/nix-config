#!/usr/bin/env bash

set -euo pipefail

generator="$1"
module_version=$(cat /sys/module/nvidia/version 2>/dev/null || true)
if [ -z "$module_version" ]; then
  echo "NVIDIA kernel module is not loaded; skipping CDI generation" >&2
  exit 1
fi

library_path=/run/opengl-driver/lib/libnvidia-ml.so.1
if [ ! -e "$library_path" ]; then
  echo "Missing $library_path; cannot generate a booted CDI specification" >&2
  exit 1
fi

library=$(readlink -f "$library_path")
library_version="${library##*libnvidia-ml.so.}"
if [ "$module_version" != "$library_version" ]; then
  echo "NVIDIA module $module_version does not match active NVML $library_version" >&2
  exit 1
fi

runtime_dir="$RUNTIME_DIRECTORY"
staging=$(mktemp -d "$runtime_dir/.nvidia-cdi.XXXXXX")
temp=$(mktemp "$runtime_dir/.nvidia-cdi.XXXXXX")
trap 'rm -rf "$staging" "$temp" "$temp.next"' EXIT

export PATH=/run/nvidia-booted-bin/bin:$PATH
RUNTIME_DIRECTORY="$staging" "$generator"

append_mount=".containerEdits.mounts[.containerEdits.mounts | length] = {hostPath: \$path, containerPath: \$path, options: [\"ro\", \"nosuid\", \"nodev\", \"bind\"]}"
if [ -d /run/nvidia-pinned-64 ] && [ -n "$(ls -A /run/nvidia-pinned-64)" ]; then
  cp -f "$staging/nvidia-container-toolkit.json" "$temp"
  for link in /run/nvidia-pinned-64/*; do
    pkg=$(readlink -f "$link")
    jq --arg path "$pkg" "$append_mount" "$temp" > "$temp.next"
    mv -f "$temp.next" "$temp"
  done
else
  driver_lib=$(dirname "$(dirname "$library")")
  jq --arg path "$driver_lib" "$append_mount" "$staging/nvidia-container-toolkit.json" > "$temp"
fi
chmod 0644 "$temp"
mv -f "$temp" "$runtime_dir/nvidia-container-toolkit.json"
