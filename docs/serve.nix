{
  lib,
  docs,
  caddy,
  writeShellApplication,

  open-webpage ? true,
  xdg-utils,
}:
writeShellApplication {
  name = "serve-docs";
  runtimeInputs = [ caddy ] ++ (lib.optional open-webpage xdg-utils);
  text = ''
    for ((port=8080; port<=8100; port++)); do
      if ! (echo >/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
        break
      fi
    done

    caddy file-server --listen ":$port" --root ${docs} &
    ${lib.optionalString open-webpage "xdg-open http://localhost:$port"}
    wait
  '';

  passthru.discovery = false;
}
