# shellcheck disable=SC2148

if [ "$#" -ne 2 ]; then
  usage_die "usage: nix-pool-pin <container> <toplevel>"
fi
name="$1"
toplevel="$2"
case "$name" in
*[!A-Za-z0-9_.-]* | "")
  usage_die "invalid container name: $name"
  ;;
esac
if [ ! -x "$toplevel/init" ]; then
  die "not a NixOS toplevel (missing $toplevel/init): $toplevel"
fi
host_profile="/nix/var/nix/profiles/incus/$name/system"
pool_gcroot="$STATE_DIR/gcroots/incus/$name/system"
install -d -m 0755 "$(dirname "$host_profile")"
ln -sfn "$toplevel" "$host_profile"
install -d -m 0755 /nix/var/nix/gcroots/auto
ln -sfn "$toplevel" "/nix/var/nix/gcroots/auto/incus-$name"
install -d -m 0755 "$(dirname "$pool_gcroot")"
ln -sfn "$toplevel" "$pool_gcroot"
echo "pinned $name -> $toplevel"
