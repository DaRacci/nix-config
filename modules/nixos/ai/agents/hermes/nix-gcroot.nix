{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (builtins)
    listToAttrs
    ;
  inherit (lib)
    getExe
    getExe'
    mkEnableOption
    mkIf
    nameValuePair
    ;
  inherit (pkgs)
    uutils-coreutils-noprefix
    writeShellScriptBin
    ;

  uutils =
    [
      "basename"
      "chown"
      "dirname"
      "printf"
      "readlink"
      "realpath"
      "rm"
      "tr"
    ]
    |> map (cmd: nameValuePair cmd (getExe' uutils-coreutils-noprefix cmd))
    |> listToAttrs;

  cfg = config.services.ai-agent.nixGcroot;
  hermes = config.services.hermes-agent;

  spoolDir = "${hermes.stateDir}/.hermes/state/gcroots/requests";

  helper = writeShellScriptBin "hermes-nix-gcroot" ''
    set -eu

    state_dir='${hermes.stateDir}'
    spool='${spoolDir}'
    real_state=$(${uutils.readlink} -f -- "$state_dir")

    for request in "$spool"/*; do
      [ -f "$request" ] || continue
      case "''${request##*/}" in
        .*) continue ;;
      esac

      container_path=
      IFS= read -r container_path < "$request" || true
      container_path=$(${uutils.printf} '%s' "$container_path" | ${uutils.tr} -d '\r')
      if [ -z "$container_path" ]; then
        ${uutils.rm} -f -- "$request"
        continue
      fi

      case "$container_path" in
        /data/*) host_path="$state_dir/''${container_path#/data/}" ;;
        /home/hermes/*) host_path="$state_dir/home/''${container_path#/home/hermes/}" ;;
        *)
          ${uutils.rm} -f -- "$request"
          continue
          ;;
      esac

      case "$host_path" in
        */.direnv/*) ;;
        *)
          ${uutils.rm} -f -- "$request"
          continue
          ;;
      esac

      real_parent=$(${uutils.realpath} -e -- "$(${uutils.dirname} -- "$host_path")" 2>/dev/null || true)
      case "$real_parent" in
        "$real_state"/*) ;;
        *)
          ${uutils.rm} -f -- "$request"
          continue
          ;;
      esac
      host_path="$real_parent/$(${uutils.basename} -- "$host_path")"

      if [ ! -L "$host_path" ]; then
        ${uutils.rm} -f -- "$request"
        continue
      fi

      target=$(${uutils.readlink} -f -- "$host_path" 2>/dev/null || true)
      case "$target" in
        /nix/store/*) ;;
        *)
          ${uutils.rm} -f -- "$request"
          continue
          ;;
      esac

      if ! ${getExe' pkgs.nix "nix-store"} --add-root "$host_path" --indirect -r "$target" >/dev/null 2>&1; then
        echo "hermes-nix-gcroot: failed to root $host_path -> $target" >&2
      else
        ${uutils.chown} -h '${hermes.user}:${hermes.group}' "$host_path" 2>/dev/null || true
      fi
      ${uutils.rm} -f -- "$request"
    done
  '';
in
{
  options.services.ai-agent.nixGcroot.enable =
    mkEnableOption "host-side GC roots for Hermes container direnv profiles";

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = hermes.container.enable;
        message = "services.ai-agent.nixGcroot needs services.hermes-agent.container.enable: the requests come from the container.";
      }
    ];

    systemd = {
      tmpfiles.rules = [
        "d ${hermes.stateDir}/.hermes/state/gcroots 0755 ${hermes.user} ${hermes.group} - -"
        "d ${spoolDir} 0750 ${hermes.user} ${hermes.group} - -"
      ];

      paths.hermes-nix-gcroot = {
        description = "Watch for Hermes container direnv GC-root requests";
        wantedBy = [ "paths.target" ];
        pathConfig.DirectoryNotEmpty = spoolDir;
      };

      services.hermes-nix-gcroot = {
        description = "Register GC roots for Hermes container direnv profiles";
        after = [ "local-fs.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = getExe helper;
          PrivateTmp = true;
        };
      };
    };
  };
}
