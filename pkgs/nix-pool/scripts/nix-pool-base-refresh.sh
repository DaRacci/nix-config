# shellcheck disable=SC2148

require_marker "$MAINTENANCE_MARKER" "stop nix-pool containers and create $MAINTENANCE_MARKER, then rerun"
"$SYSTEMCTL_BIN" stop nix-pool-daemon.service nix-pool-mount.service nix-pool-base-mount.service || true
mkdir -p /nix/store/.links /nix/var/nix/profiles /nix/var/nix/temproots /nix/var/nix/gcroots
stop_host_daemon
snap="${SNAPSHOT_PREFIX}$(date -u +%Y%m%dT%H%M%SZ)"
checkpoint_host_db
create_base_snapshot "$snap"
start_host_daemon
printf '%s\n' "$snap" >"$ACTIVE_FILE"
"$SYSTEMCTL_BIN" start nix-pool-base-mount.service nix-pool-mount.service nix-pool-daemon.service
echo "base refreshed to $DATASET@$snap; restart pool containers"
