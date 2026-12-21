# shellcheck disable=SC2148

if [ "$#" -lt 1 ]; then
  usage_die "usage: nix-pool-ctl <create|publish|promote|pin|base-refresh|gc> ..."
fi
cmd="$1"
shift
case "$cmd" in
create)
  if [ "$#" -ne 2 ]; then
    usage_die "usage: nix-pool-ctl create <container> <toplevel>"
  fi
  name="$1"
  toplevel="$2"
  nix-pool-pin "$name" "$toplevel"
  nix-pool-publish "$toplevel"
  "$INCUS_BIN" init "$name" --empty -p default -p "$INCUS_PROFILE"
  "$INCUS_BIN" config set "$name" security.idmap.isolated true
  "$INCUS_BIN" config set "$name" raw.lxc "lxc.init.cmd=/nix/var/nix/profiles/system/init"
  "$INCUS_BIN" config device add "$name" nixprofiles disk source="/nix/var/nix/profiles/incus/$name" path="/nix/var/nix/profiles" readonly=true shift=true
  "$INCUS_BIN" start "$name"
  ;;
publish)
  exec nix-pool-publish "$@"
  ;;
promote)
  exec nix-pool-promote "$@"
  ;;
pin)
  exec nix-pool-pin "$@"
  ;;
gc)
  exec nix-pool-gc "$@"
  ;;
base-refresh)
  exec nix-pool-base-refresh "$@"
  ;;
*)
  usage_die "unknown command: $cmd"
  ;;
esac
