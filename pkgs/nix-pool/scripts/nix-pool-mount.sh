# shellcheck disable=SC2148

mkdir -p "$STORE_MOUNT"
if mounted "$STORE_MOUNT"; then
  echo "pool overlay already mounted at $STORE_MOUNT"
  exit 0
fi
mount -t overlay overlay -o "$OVERLAY_OPTIONS" "$STORE_MOUNT"
mountpoint -q "$STORE_MOUNT"
echo "mounted pool overlay at $STORE_MOUNT"
