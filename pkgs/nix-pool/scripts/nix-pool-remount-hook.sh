# shellcheck disable=SC2148

store_dir="${1:-$STORE_MOUNT}"
if [ "$store_dir" != "$STORE_MOUNT" ]; then
  die "unexpected remount target: $store_dir"
fi
require_marker "$GC_MARKER" "remount requested outside maintenance window ($GC_MARKER missing); stop pool containers and create the marker"
unmount_if_mounted "$store_dir"
mount -t overlay overlay -o "$OVERLAY_OPTIONS" "$store_dir"
mountpoint -q "$store_dir"
