# shellcheck disable=SC2148

if [ "$#" -eq 0 ]; then
  usage_die "usage: nix-pool-promote <store-path>..."
fi
"$HOST_NIX_BIN" copy --from "$POOL_SOCKET" "$@"
