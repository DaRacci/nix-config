# Wait for the Cloudflare API to become reachable before ACME order units run.
{ lib, pkgs }:
pkgs.writeShellScript "wait-for-dns" ''
  attempt=0
  while [ "$attempt" -lt 60 ]; do
    if ${lib.getExe pkgs.curl} --silent --max-time 5 --output /dev/null \
      https://api.cloudflare.com/client/v4/; then
      exit 0
    fi
    attempt=$((attempt + 1))
    sleep 2
  done
  echo "DNS still unavailable after 120s; continuing" >&2
''
