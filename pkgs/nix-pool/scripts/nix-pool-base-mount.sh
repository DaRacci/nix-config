# shellcheck disable=SC2148

if ! [ -s "$ACTIVE_FILE" ]; then
  die "missing active base snapshot file: $ACTIVE_FILE"
fi
snap="$(cat "$ACTIVE_FILE")"
mkdir -p "$LOWER_MOUNT"
if mounted "$LOWER_MOUNT"; then
  echo "base snapshot already mounted at $LOWER_MOUNT"
  exit 0
fi
mount -t zfs -o ro "$DATASET@$snap" "$LOWER_MOUNT"
mountpoint -q "$LOWER_MOUNT"
echo "mounted $DATASET@$snap read-only at $LOWER_MOUNT"
