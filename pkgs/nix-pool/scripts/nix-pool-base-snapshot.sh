# shellcheck disable=SC2148

mkdir -p "$STATE_DIR"
if [ -s "$ACTIVE_FILE" ]; then
  current="$(cat "$ACTIVE_FILE")"
  if "$ZFS_BIN" list -H -t snapshot "$DATASET@$current" >/dev/null 2>&1; then
    echo "active base snapshot $DATASET@$current already exists"
    exit 0
  fi
fi
snap="$("$ZFS_BIN" list -H -t snapshot -o name -s creation "$DATASET" 2>/dev/null | sed -n "s|^$DATASET@\($SNAPSHOT_PREFIX.*\)$|\1|p" | tail -n 1 || true)"
if [ -z "$snap" ]; then
  snap="${SNAPSHOT_PREFIX}bootstrap"
  mkdir -p /nix/store/.links /nix/var/nix/profiles /nix/var/nix/temproots /nix/var/nix/gcroots
  stop_host_daemon
  checkpoint_host_db
  create_base_snapshot "$snap"
  start_host_daemon
fi
printf '%s\n' "$snap" >"$ACTIVE_FILE"
echo "active base snapshot: $DATASET@$snap"
