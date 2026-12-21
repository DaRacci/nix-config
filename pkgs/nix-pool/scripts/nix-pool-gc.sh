# shellcheck disable=SC2148

require_marker "$GC_MARKER" "stop pool containers and create $GC_MARKER, then run GC"
"$POOL_NIX_BIN" store gc --store "$POOL_SOCKET"
