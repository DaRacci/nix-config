# shellcheck disable=SC2148

if [ "$#" -eq 0 ]; then
  usage_die "usage: nix-pool-publish <store-path>..."
fi
if [ -n "$HOST_KEY_PATH" ]; then
  for path in "$@"; do
    while read -r dep; do
      [ -n "$dep" ] || continue
      "$HOST_NIX_BIN" store sign --key-file "$HOST_KEY_PATH" "$dep" >/dev/null 2>&1 || true
    done < <("$HOST_NIX_BIN" path-info -r "$path")
  done
  "$HOST_NIX_BIN" copy --to "$POOL_SOCKET" "$@"
else
  "$HOST_NIX_BIN" copy --no-check-sigs --to "$POOL_SOCKET" "$@"
fi
