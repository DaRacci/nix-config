#!/usr/bin/env bash

set -euo pipefail

module_version=$(cat /sys/module/nvidia/version 2>/dev/null || true)
if [ -z "$module_version" ]; then
  exit 0
fi

library=/run/opengl-driver/lib/libnvidia-ml.so.1
if [ ! -e "$library" ]; then
  echo "NVIDIA module $module_version is loaded, but $library is missing" >&2
  exit 1
fi

resolved=$(readlink -f "$library")
library_version="${resolved##*libnvidia-ml.so.}"
if [ "$module_version" = "$library_version" ]; then
  exit 0
fi

echo "NVIDIA userspace $library_version does not match loaded module $module_version; restoring active links" >&2
if [ -e /run/booted-system ]; then
  booted=/run/booted-system
else
  booted=""
fi
nvidia-active-graphics /run/current-system "$booted"

resolved=$(readlink -f "$library")
library_version="${resolved##*libnvidia-ml.so.}"
if [ "$module_version" != "$library_version" ]; then
  echo "NVIDIA module $module_version still does not match userspace $library_version" >&2
  exit 1
fi
