# shellcheck disable=SC2148

out=/var/lib/prometheus-node-exporter/textfile/nix-pool.prom
mkdir -p "$(dirname "$out")"
daemon=0
if "$SYSTEMCTL_BIN" is-active --quiet nix-pool-daemon.service; then daemon=1; fi
mounted_flag=0
if mounted "$STORE_MOUNT"; then mounted_flag=1; fi
base=0
if [ -s "$ACTIVE_FILE" ]; then base=1; fi
tmp="$(mktemp "$out.XXXXXX")"
cat >"$tmp" <<EOF
# HELP nix_pool_daemon_up Whether the shared pool Nix daemon is active.
# TYPE nix_pool_daemon_up gauge
nix_pool_daemon_up $daemon
# HELP nix_pool_overlay_mounted Whether the merged pool overlay is mounted.
# TYPE nix_pool_overlay_mounted gauge
nix_pool_overlay_mounted $mounted_flag
# HELP nix_pool_base_snapshot_selected Whether a base snapshot is selected.
# TYPE nix_pool_base_snapshot_selected gauge
nix_pool_base_snapshot_selected $base
EOF
chmod 0644 "$tmp"
mv "$tmp" "$out"
