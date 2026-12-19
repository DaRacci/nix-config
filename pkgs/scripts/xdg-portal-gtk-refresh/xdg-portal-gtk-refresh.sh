#!/usr/bin/env bash

set -euo pipefail

unit="xdg-desktop-portal-gtk.service"
config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
state_dir="$state_home/xdg-portal-gtk-refresh"
fingerprint_file="$state_dir/gtk-config.sha256"

config_files=()
for path in "$config_home/gtk-3.0/gtk.css" "$config_home/gtk-3.0/settings.ini"; do
  if [[ -f "$path" ]]; then
    config_files+=("$path")
  fi
done

if (( ${#config_files[@]} == 0 )); then
  exit 0
fi

fingerprint=$(sha256sum -- "${config_files[@]}" | sha256sum | cut -d ' ' -f 1)
stored_fingerprint=""
if [[ -f "$fingerprint_file" ]]; then
  stored_fingerprint=$(<"$fingerprint_file")
fi

if [[ "$stored_fingerprint" != "$fingerprint" ]]; then
  mkdir -p "$state_dir"
  printf '%s\n' "$fingerprint" > "$fingerprint_file.tmp"
  mv -f "$fingerprint_file.tmp" "$fingerprint_file"
fi

if ! systemctl --user is-active --quiet "$unit"; then
  exit 0
fi

main_pid=$(systemctl --user show --property=MainPID --value "$unit")
if [[ -z "$main_pid" || "$main_pid" == "0" || ! -d "/proc/$main_pid" ]]; then
  exit 0
fi

portal_started_at=$(stat -c %Y "/proc/$main_pid")
config_changed_at=$(stat -c %Y "$fingerprint_file")

if (( portal_started_at < config_changed_at )); then
  systemctl --user restart "$unit"
fi
