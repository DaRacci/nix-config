# shellcheck disable=SC2148

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

usage_die() {
  printf '%s\n' "$*" >&2
  exit 2
}

mounted() {
  mountpoint -q "$1"
}

unmount_if_mounted() {
  if mounted "$1"; then
    umount "$1"
  fi
}

require_marker() {
  local marker="$1"
  local message="$2"
  if [ ! -e "$marker" ]; then
    die "$message"
  fi
}

checkpoint_host_db() {
  if [ -e /nix/var/nix/db/db.sqlite ]; then
    "$SQLITE_BIN" /nix/var/nix/db/db.sqlite 'PRAGMA wal_checkpoint(TRUNCATE);' || true
  fi
}

stop_host_daemon() {
  "$SYSTEMCTL_BIN" stop nix-daemon.socket nix-daemon.service || true
}

start_host_daemon() {
  "$SYSTEMCTL_BIN" start nix-daemon.socket || true
}

create_base_snapshot() {
  local snap="$1"
  "$ZFS_BIN" snapshot "$DATASET@$snap"
  "$ZFS_BIN" hold nix-pool-base "$DATASET@$snap" || true
}
