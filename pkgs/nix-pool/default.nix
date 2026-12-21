{
  lib,
  writeShellApplication,
  coreutils,
  util-linux,
  systemd,
  sqlite,
  gnugrep,
  gnused,
  gawk,
  jq,
  findutils,
  procps,
  zfs,
  incus,
  nix,
  nixVersions,

  # Defaults mirror the `server.nixPool` NixOS option defaults,
  # when used by the module these get overridden from its resolved config.
  stateDir ? "/var/lib/nixito/pool/state",
  storeMount ? "/run/nixito/pool/merged/nix/store",
  lowerMount ? "/run/nixito/base/active/nix",
  upperDir ? "/var/lib/nixito/pool/upper",
  workDir ? "/var/lib/nixito/pool/work",
  activeFile ? "${stateDir}/base.active",
  socketPath ? "${stateDir}/daemon-socket/socket",
  gcMarker ? "/run/nixito/pool/gc-maintenance",
  maintenanceMarker ? "/run/nixito/pool/maintenance",
  dataset ? "rpool/nix",
  snapshotPrefix ? "base-",
  incusProfileName ? "nix-pool",
  hostKeyPath ? null,
  overlayOptions ? null,
  zfsPackage ? zfs,
  incusPackage ? incus,
  hostNixPackage ? nix,
  poolNixPackage ? nixVersions.latest,
  systemdPackage ? systemd,
  ...
}:
let
  inherit (builtins)
    readFile
    ;
  inherit (lib)
    cli
    concatStringsSep
    escapeShellArg
    getExe
    getExe'
    ;

  plainOptionsFormat = optionName: {
    option = "${optionName}";
    sep = "=";
    explicitBool = true;
  };

  computedOverlayOptions = concatStringsSep "," (
    cli.toCommandLine plainOptionsFormat {
      lowerdir = "${lowerMount}/store";
      upperdir = upperDir;
      workdir = workDir;
      index = "off";
      metacopy = "off";
      redirect_dir = "off";
    }
  );

  # Baked-in per-host config, prepended to every script body.
  configText = ''
    export PATH=${escapeShellArg "${zfsPackage}/sbin"}:$PATH
    export STATE_DIR=${escapeShellArg stateDir}
    export STORE_MOUNT=${escapeShellArg storeMount}
    export LOWER_MOUNT=${escapeShellArg lowerMount}
    export ACTIVE_FILE=${escapeShellArg activeFile}
    export POOL_SOCKET=${escapeShellArg "unix://${socketPath}"}
    export GC_MARKER=${escapeShellArg gcMarker}
    export MAINTENANCE_MARKER=${escapeShellArg maintenanceMarker}
    export DATASET=${escapeShellArg dataset}
    export SNAPSHOT_PREFIX=${escapeShellArg snapshotPrefix}
    export OVERLAY_OPTIONS=${
      escapeShellArg (if overlayOptions != null then overlayOptions else computedOverlayOptions)
    }
    export INCUS_PROFILE=${escapeShellArg incusProfileName}
    export HOST_KEY_PATH=${escapeShellArg (if hostKeyPath != null then hostKeyPath else "")}
    export ZFS_BIN=${escapeShellArg (getExe zfsPackage)}
    export HOST_NIX_BIN=${escapeShellArg (getExe hostNixPackage)}
    export POOL_NIX_BIN=${escapeShellArg (getExe poolNixPackage)}
    export INCUS_BIN=${escapeShellArg (getExe incusPackage)}
    export SYSTEMCTL_BIN=${escapeShellArg (getExe' systemdPackage "systemctl")}
    export SQLITE_BIN=${escapeShellArg (getExe sqlite)}
  '';

  libText = readFile ./lib.sh;

  commonRuntimeInputs = [
    coreutils
    util-linux
    systemd
    sqlite
    gnugrep
    gnused
    gawk
    jq
    findutils
    procps
    zfsPackage
  ];

  mkScript =
    name: extraRuntimeInputs:
    writeShellApplication {
      inherit name;
      runtimeInputs = commonRuntimeInputs ++ extraRuntimeInputs;
      text = ''
        set -euo pipefail
        ${configText}
        ${libText}
        ${readFile (./scripts + "/${name}.sh")}
      '';
      meta = {
        description = "Incus Nix store pool script: ${name}";
        maintainers = [ lib.maintainers.racci ];
        license = lib.licenses.mit;
        mainProgram = name;
        platforms = lib.platforms.linux;
      };
    };

  baseSnapshot = mkScript "nix-pool-base-snapshot" [ ];
  baseMount = mkScript "nix-pool-base-mount" [ ];
  baseUnmount = mkScript "nix-pool-base-unmount" [ ];
  overlayMount = mkScript "nix-pool-mount" [ ];
  overlayUnmount = mkScript "nix-pool-unmount" [ ];
  remountHook = mkScript "nix-pool-remount-hook" [ ];
  publish = mkScript "nix-pool-publish" [ ];
  promote = mkScript "nix-pool-promote" [ ];
  pin = mkScript "nix-pool-pin" [ ];
  gc = mkScript "nix-pool-gc" [ ];
  baseRefresh = mkScript "nix-pool-base-refresh" [ ];
  health = mkScript "nix-pool-health" [ ];
  ctl = mkScript "nix-pool-ctl" [
    pin
    publish
    promote
    gc
    baseRefresh
  ];
in
{
  nix-pool-base-snapshot = baseSnapshot;
  nix-pool-base-mount = baseMount;
  nix-pool-base-unmount = baseUnmount;
  nix-pool-mount = overlayMount;
  nix-pool-unmount = overlayUnmount;
  nix-pool-remount-hook = remountHook;
  nix-pool-publish = publish;
  nix-pool-promote = promote;
  nix-pool-pin = pin;
  nix-pool-gc = gc;
  nix-pool-base-refresh = baseRefresh;
  nix-pool-health = health;
  nix-pool-ctl = ctl;
}
