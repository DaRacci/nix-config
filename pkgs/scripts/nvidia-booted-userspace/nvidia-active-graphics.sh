#!/usr/bin/env bash

set -euo pipefail

current="$1"
booted="$2"
installed_version=$(cat "$current/nvidia-version" 2>/dev/null || true)
module_version=$(cat /sys/module/nvidia/version 2>/dev/null || true)

replace_link() {
  local path="$1"
  local target="$2"
  local old_target
  old_target=$(readlink -f "$path" 2>/dev/null || true)
  ln -sfnT "$target" "$path.tmp"
  mv -Tf "$path.tmp" "$path"
  case "$old_target" in
    /run/nvidia-booted-graphics.*)
      rm -rf -- "$old_target"
      ;;
  esac
}

link_generation_graphics() {
  local source="$1"
  local path="$2"
  local generation_link="$3"
  local target=""
  local rule_path rule_target

  if [ -e "$generation_link" ]; then
    target="$generation_link"
  elif [ -f "$source/etc/tmpfiles.d/graphics-driver.conf" ]; then
    while read -r _ rule_path _ _ _ _ rule_target; do
      if [ "$rule_path" = "'$path'" ]; then
        target="$rule_target"
        break
      fi
    done < "$source/etc/tmpfiles.d/graphics-driver.conf"
  fi

  if [ -n "$target" ]; then
    replace_link "$path" "$target"
  else
    echo "Cannot find the graphics environment for $path in $source" >&2
  fi
}

link_generation_bin() {
  local source="$1"
  local path="$2"
  local generation_link="$3"
  local legacy_path="$4"
  local target=""

  if [ -e "$generation_link" ]; then
    target="$generation_link"
  elif [ -e "$legacy_path" ]; then
    target=$(dirname "$(dirname "$(readlink -f "$legacy_path")")")
  fi

  if [ -n "$target" ]; then
    replace_link "$path" "$target"
  else
    echo "Cannot find the NVIDIA bin directory for $path in $source" >&2
  fi
}

merge_pinned_graphics() {
  local base_env="$1"
  local pinned_dir="$2"
  local output_link="$3"
  local merged link pkg

  if [ ! -d "$base_env" ] || [ ! -d "$pinned_dir" ] || [ -z "$(ls -A "$pinned_dir")" ]; then
    return 1
  fi

  merged=$(mktemp -d /run/nvidia-booted-graphics.XXXXXX)
  chmod 0755 "$merged"
  if ! cp -rs --no-preserve=mode "$base_env/." "$merged/"; then
    rm -rf -- "$merged"
    return 1
  fi
  for link in "$pinned_dir"/*; do
    if ! pkg=$(readlink -f "$link"); then
      rm -rf -- "$merged"
      return 1
    fi
    if ! cp -rs -f --no-preserve=mode "$pkg/." "$merged/"; then
      rm -rf -- "$merged"
      return 1
    fi
  done
  replace_link "$output_link" "$merged"
  return 0
}

if [ -n "$booted" ] && [ "$module_version" != "$installed_version" ]; then
  if ! merge_pinned_graphics "$current/graphics-drivers-base" "$booted/nvidia-pinned-64" /run/opengl-driver; then
    link_generation_graphics "$booted" /run/opengl-driver "$booted/graphics-drivers"
  fi
  if [ -e "$current/graphics-drivers-32" ]; then
    if ! merge_pinned_graphics "$current/graphics-drivers-base-32" "$booted/nvidia-pinned-32" /run/opengl-driver-32; then
      link_generation_graphics "$booted" /run/opengl-driver-32 "$booted/graphics-drivers-32"
    fi
  else
    rm -f -- /run/opengl-driver-32
  fi
  link_generation_bin "$booted" /run/nvidia-booted-bin "$booted/nvidia-bin" "$booted/sw/bin/nvidia-smi"
  if [ -e "$current/nvidia-settings-bin" ]; then
    link_generation_bin "$booted" /run/nvidia-booted-settings "$booted/nvidia-settings-bin" "$booted/sw/bin/nvidia-settings"
  else
    rm -f -- /run/nvidia-booted-settings
  fi
  if [ -d "$booted/nvidia-pinned-64" ]; then
    replace_link /run/nvidia-pinned-64 "$booted/nvidia-pinned-64"
  else
    rm -f -- /run/nvidia-pinned-64
  fi
else
  link_generation_graphics "$current" /run/opengl-driver "$current/graphics-drivers"
  if [ -e "$current/graphics-drivers-32" ]; then
    link_generation_graphics "$current" /run/opengl-driver-32 "$current/graphics-drivers-32"
  else
    rm -f -- /run/opengl-driver-32
  fi
  link_generation_bin "$current" /run/nvidia-booted-bin "$current/nvidia-bin" "$current/sw/bin/nvidia-smi"
  if [ -e "$current/nvidia-settings-bin" ]; then
    link_generation_bin "$current" /run/nvidia-booted-settings "$current/nvidia-settings-bin" "$current/sw/bin/nvidia-settings"
  else
    rm -f -- /run/nvidia-booted-settings
  fi
  replace_link /run/nvidia-pinned-64 "$current/nvidia-pinned-64"
fi
