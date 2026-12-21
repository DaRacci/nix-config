{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    cli
    concatStringsSep
    escapeShellArg
    escapeURL
    generators
    getExe
    hasPrefix
    makeBinPath
    mkIf
    mkMerge
    optional
    optionalAttrs
    optionalString
    ;

  cfg = config.server.nixPool;

  storeMount = "${cfg.storeRoot}/nix/store";
  lowerMount = "${cfg.lower.mountRoot}/nix";
  activeFile = "${cfg.stateDir}/base.active";
  socketPath = "${cfg.stateDir}/daemon-socket/socket";
  poolSocket = "unix://${socketPath}";
  gcMarker = "/run/nixito/pool/gc-maintenance";
  zfsPkg = config.boot.zfs.package;
  zfs = "${zfsPkg}/sbin/zfs";
  poolNix = "${cfg.package}/bin/nix";
  hostNix = "${config.nix.package}/bin/nix";
  incus = "${config.virtualisation.incus.package}/bin/incus";
  systemctl = "${config.systemd.package}/bin/systemctl";
  poolKeyPath = config.sops.secrets.${cfg.signing.poolKeySecret}.path;
  hostKeyPath =
    if cfg.signing.hostKeySecret != null then
      config.sops.secrets.${cfg.signing.hostKeySecret}.path
    else
      null;

  commonPath = makeBinPath [
    pkgs.coreutils
    pkgs.util-linux
    pkgs.systemd
    pkgs.sqlite
    pkgs.gnugrep
    pkgs.gnused
    pkgs.gawk
    pkgs.jq
    pkgs.findutils
    pkgs.procps
  ];

  plainOptionsFormat = optionName: {
    option = "${optionName}";
    sep = "=";
    explicitBool = true;
  };

  overlayOptions = concatStringsSep "," (
    cli.toCommandLine plainOptionsFormat {
      lowerdir = "${lowerMount}/store";
      upperdir = cfg.upperDir;
      workdir = cfg.workDir;
      index = "off";
      metacopy = "off";
      redirect_dir = "off";
    }
  );

  nixConf = generators.toKeyValue { mkKeyValue = k: v: "${k} = ${v}"; } {
    store = "local-overlay://?${
      concatStringsSep "&" (
        cli.toCommandLine plainOptionsFormat {
          root = cfg.storeRoot;
          lower-store = escapeURL "local?root=${cfg.lower.mountRoot}&read-only=true";
          upper-layer = cfg.upperDir;
          state = cfg.stateDir;
          log = cfg.logDir;
          check-mount = "true";
          remount-hook = getExe remountHook;
        }
      )
    }";
    extra-experimental-features = "nix-command flakes local-overlay-store read-only-local-store";
    allowed-users = "*";
    trusted-users = "root";
    require-sigs = "true";
    sandbox = "true";
    sandbox-fallback = "false";
    auto-optimise-store = "false";
    keep-outputs = "true";
    keep-derivations = "true";
    max-jobs = toString cfg.daemon.maxJobs;
    build-users-group = "nixbld";
    secret-key-files = poolKeyPath;
    trusted-public-keys = concatStringsSep " " (
      cfg.daemon.publicKeys
      ++ [ cfg.signing.poolPublicKey ]
      ++ optional (cfg.signing.hostPublicKey != null) cfg.signing.hostPublicKey
    );
    substituters = concatStringsSep " " cfg.daemon.substituters;
    trusted-substituters = concatStringsSep " " cfg.daemon.substituters;
  };
  nixConfFile = pkgs.writeText "nix-pool-nix.conf" nixConf;

  baseSnapshot = pkgs.writeShellScriptBin "nix-pool-base-snapshot" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    stateDir=${escapeShellArg cfg.stateDir}
    dataset=${escapeShellArg cfg.lower.dataset}
    prefix=${escapeShellArg cfg.lower.snapshotPrefix}
    activeFile=${escapeShellArg activeFile}
    zfs=${escapeShellArg zfs}
    sqlite=${escapeShellArg "${pkgs.sqlite}/bin/sqlite3"}
    systemctl=${escapeShellArg systemctl}
    mkdir -p "$stateDir"
    if [ -s "$activeFile" ]; then
      current="$(cat "$activeFile")"
      if "$zfs" list -H -t snapshot "$dataset@$current" >/dev/null 2>&1; then
        echo "active base snapshot $dataset@$current already exists"
        exit 0
      fi
    fi
    snap="$("$zfs" list -H -t snapshot -o name -s creation "$dataset" 2>/dev/null | sed -n "s|^$dataset@\\($prefix.*\\)$|\\1|p" | tail -n 1 || true)"
    if [ -z "$snap" ]; then
      snap=${escapeShellArg (cfg.lower.snapshotPrefix + "bootstrap")}
      mkdir -p /nix/store/.links /nix/var/nix/profiles /nix/var/nix/temproots /nix/var/nix/gcroots
      "$systemctl" stop nix-daemon.socket nix-daemon.service || true
      if [ -e /nix/var/nix/db/db.sqlite ]; then
        "$sqlite" /nix/var/nix/db/db.sqlite 'PRAGMA wal_checkpoint(TRUNCATE);' || true
      fi
      "$zfs" snapshot "$dataset@$snap"
      "$zfs" hold nix-pool-base "$dataset@$snap" || true
      "$systemctl" start nix-daemon.socket || true
    fi
    printf '%s\n' "$snap" > "$activeFile"
    echo "active base snapshot: $dataset@$snap"
  '';

  baseMount = pkgs.writeShellScriptBin "nix-pool-base-mount" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    dataset=${escapeShellArg cfg.lower.dataset}
    activeFile=${escapeShellArg activeFile}
    mountPoint=${escapeShellArg lowerMount}
    if ! [ -s "$activeFile" ]; then
      echo "missing active base snapshot file: $activeFile" >&2
      exit 1
    fi
    snap="$(cat "$activeFile")"
    mkdir -p "$mountPoint"
    if mountpoint -q "$mountPoint"; then
      echo "base snapshot already mounted at $mountPoint"
      exit 0
    fi
    mount -t zfs -o ro "$dataset@$snap" "$mountPoint"
    mountpoint -q "$mountPoint"
    echo "mounted $dataset@$snap read-only at $mountPoint"
  '';

  baseUnmount = pkgs.writeShellScriptBin "nix-pool-base-unmount" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    mountPoint=${escapeShellArg lowerMount}
    if mountpoint -q "$mountPoint"; then
      umount "$mountPoint"
    fi
  '';

  overlayMount = pkgs.writeShellScriptBin "nix-pool-mount" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    storeMount=${escapeShellArg storeMount}
    mkdir -p "$storeMount"
    if mountpoint -q "$storeMount"; then
      echo "pool overlay already mounted at $storeMount"
      exit 0
    fi
    mount -t overlay overlay -o ${escapeShellArg overlayOptions} "$storeMount"
    mountpoint -q "$storeMount"
    echo "mounted pool overlay at $storeMount"
  '';

  overlayUnmount = pkgs.writeShellScriptBin "nix-pool-unmount" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    storeMount=${escapeShellArg storeMount}
    if mountpoint -q "$storeMount"; then
      umount "$storeMount"
    fi
  '';

  remountHook = pkgs.writeShellScriptBin "nix-pool-remount-hook" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    storeDir="''${1:-${storeMount}}"
    marker=${escapeShellArg gcMarker}
    if [ "$storeDir" != ${escapeShellArg storeMount} ]; then
      echo "unexpected remount target: $storeDir" >&2
      exit 1
    fi
    if [ ! -e "$marker" ]; then
      echo "remount requested outside maintenance window ($marker missing); stop pool containers and create the marker" >&2
      exit 1
    fi
    if mountpoint -q "$storeDir"; then
      umount "$storeDir"
    fi
    mount -t overlay overlay -o ${escapeShellArg overlayOptions} "$storeDir"
    mountpoint -q "$storeDir"
  '';

  publish = pkgs.writeShellScriptBin "nix-pool-publish" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    if [ "$#" -eq 0 ]; then
      echo "usage: nix-pool-publish <store-path>..." >&2
      exit 2
    fi
    hostNix=${escapeShellArg hostNix}
    poolSocket=${escapeShellArg poolSocket}
    ${optionalString (hostKeyPath != null) ''
      hostKey=${escapeShellArg hostKeyPath}
      for path in "$@"; do
        while read -r dep; do
          [ -n "$dep" ] || continue
          "$hostNix" store sign --key-file "$hostKey" "$dep" >/dev/null 2>&1 || true
        done < <("$hostNix" path-info -r "$path")
      done
      "$hostNix" copy --to "$poolSocket" "$@"
    ''}
    ${optionalString (hostKeyPath == null) ''
      "$hostNix" copy --no-check-sigs --to "$poolSocket" "$@"
    ''}
  '';

  promote = pkgs.writeShellScriptBin "nix-pool-promote" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    if [ "$#" -eq 0 ]; then
      echo "usage: nix-pool-promote <store-path>..." >&2
      exit 2
    fi
    hostNix=${escapeShellArg hostNix}
    poolSocket=${escapeShellArg poolSocket}
    "$hostNix" copy --from "$poolSocket" "$@"
  '';

  pin = pkgs.writeShellScriptBin "nix-pool-pin" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    if [ "$#" -ne 2 ]; then
      echo "usage: nix-pool-pin <container> <toplevel>" >&2
      exit 2
    fi
    name="$1"
    toplevel="$2"
    case "$name" in
      *[!A-Za-z0-9_.-]*|"")
        echo "invalid container name: $name" >&2
        exit 2
        ;;
    esac
    if [ ! -x "$toplevel/init" ]; then
      echo "not a NixOS toplevel (missing $toplevel/init): $toplevel" >&2
      exit 1
    fi
    hostProfile="/nix/var/nix/profiles/incus/$name/system"
    poolGcroot=${escapeShellArg cfg.stateDir}"/gcroots/incus/$name/system"
    install -d -m 0755 "$(dirname "$hostProfile")"
    ln -sfn "$toplevel" "$hostProfile"
    install -d -m 0755 /nix/var/nix/gcroots/auto
    ln -sfn "$toplevel" "/nix/var/nix/gcroots/auto/incus-$name"
    install -d -m 0755 "$(dirname "$poolGcroot")"
    ln -sfn "$toplevel" "$poolGcroot"
    echo "pinned $name -> $toplevel"
  '';

  ctl = pkgs.writeShellScriptBin "nix-pool-ctl" ''
    export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
    set -euo pipefail
    if [ "$#" -lt 1 ]; then
      echo "usage: nix-pool-ctl <create|publish|promote|pin|base-refresh|gc> ..." >&2
      exit 2
    fi
    cmd="$1"
    shift
    case "$cmd" in
      create)
        if [ "$#" -ne 2 ]; then
          echo "usage: nix-pool-ctl create <container> <toplevel>" >&2
          exit 2
        fi
        name="$1"
        toplevel="$2"
        ${pin}/bin/nix-pool-pin "$name" "$toplevel"
        ${publish}/bin/nix-pool-publish "$toplevel"
        ${escapeShellArg incus} init "$name" --empty -p default -p ${escapeShellArg cfg.incus.profileName}
        ${escapeShellArg incus} config set "$name" security.idmap.isolated true
        ${escapeShellArg incus} config set "$name" raw.lxc "lxc.init.cmd=/nix/var/nix/profiles/system/init"
        ${escapeShellArg incus} config device add "$name" nixprofiles disk source="/nix/var/nix/profiles/incus/$name" path="/nix/var/nix/profiles" readonly=true shift=true
        ${escapeShellArg incus} start "$name"
        ;;
      publish)
        exec ${publish}/bin/nix-pool-publish "$@"
        ;;
      promote)
        exec ${promote}/bin/nix-pool-promote "$@"
        ;;
      pin)
        exec ${pin}/bin/nix-pool-pin "$@"
        ;;
      gc)
        exec ${pkgs.writeShellScriptBin "nix-pool-gc-run" ''
          export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
          set -euo pipefail
          if [ ! -e ${escapeShellArg gcMarker} ]; then
            echo "stop pool containers and create ${gcMarker}, then run GC" >&2
            exit 1
          fi
          ${escapeShellArg poolNix} store gc --store ${escapeShellArg poolSocket}
        ''}/bin/nix-pool-gc-run
        ;;
      base-refresh)
        exec ${pkgs.writeShellScriptBin "nix-pool-base-refresh-run" ''
          export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
          set -euo pipefail
          systemctl=${escapeShellArg systemctl}
          if [ ! -e ${escapeShellArg "/run/nixito/pool/maintenance"} ]; then
            echo "stop nix-pool containers and create /run/nixito/pool/maintenance, then rerun" >&2
            exit 1
          fi
          "$systemctl" stop nix-pool-daemon.service nix-pool-mount.service nix-pool-base-mount.service || true
          mkdir -p /nix/store/.links /nix/var/nix/profiles /nix/var/nix/temproots /nix/var/nix/gcroots
          "$systemctl" stop nix-daemon.socket nix-daemon.service || true
          dataset=${escapeShellArg cfg.lower.dataset}
          sqlite=${escapeShellArg "${pkgs.sqlite}/bin/sqlite3"}
          zfs=${escapeShellArg zfs}
          snap="${cfg.lower.snapshotPrefix}$(date -u +%Y%m%dT%H%M%SZ)"
          if [ -e /nix/var/nix/db/db.sqlite ]; then
            "$sqlite" /nix/var/nix/db/db.sqlite 'PRAGMA wal_checkpoint(TRUNCATE);' || true
          fi
          "$zfs" snapshot "$dataset@$snap"
          "$zfs" hold nix-pool-base "$dataset@$snap" || true
          "$systemctl" start nix-daemon.socket || true
          printf '%s\n' "$snap" > ${escapeShellArg activeFile}
          "$systemctl" start nix-pool-base-mount.service nix-pool-mount.service nix-pool-daemon.service
          echo "base refreshed to $dataset@$snap; restart pool containers"
        ''}/bin/nix-pool-base-refresh-run
        ;;
      *)
        echo "unknown command: $cmd" >&2
        exit 2
        ;;
    esac
  '';

  health = pkgs.writeShellScriptBin "nix-pool-health" ''
        export PATH=${escapeShellArg commonPath}:${escapeShellArg "${zfsPkg}/sbin"}:$PATH
        set -euo pipefail
        out=/var/lib/prometheus-node-exporter/textfile/nix-pool.prom
        mkdir -p "$(dirname "$out")"
        daemon=0
        if ${escapeShellArg systemctl} is-active --quiet nix-pool-daemon.service; then daemon=1; fi
        mounted=0
        if mountpoint -q ${escapeShellArg storeMount}; then mounted=1; fi
        base=0
        if [ -s ${escapeShellArg activeFile} ]; then base=1; fi
        tmp="$(mktemp "$out.XXXXXX")"
        cat > "$tmp" <<EOF
    # HELP nix_pool_daemon_up Whether the shared pool Nix daemon is active.
    # TYPE nix_pool_daemon_up gauge
    nix_pool_daemon_up $daemon
    # HELP nix_pool_overlay_mounted Whether the merged pool overlay is mounted.
    # TYPE nix_pool_overlay_mounted gauge
    nix_pool_overlay_mounted $mounted
    # HELP nix_pool_base_snapshot_selected Whether a base snapshot is selected.
    # TYPE nix_pool_base_snapshot_selected gauge
    nix_pool_base_snapshot_selected $base
    EOF
        chmod 0644 "$tmp"
        mv "$tmp" "$out"
  '';
in
{
  imports = [ ./options.nix ];

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion = config.virtualisation.incus.enable;
          message = "server.nixPool requires virtualisation.incus.enable = true";
        }
        {
          assertion = (config.fileSystems."/nix".device or "") == cfg.lower.dataset;
          message = "server.nixPool.lower.dataset must match the dataset mounted at /nix";
        }
        {
          assertion = (config.fileSystems."/var/lib/nixito/pool".device or "") == cfg.zfs.poolDataset;
          message = "server.nixPool.zfs.poolDataset must match the dataset mounted at /var/lib/nixito/pool";
        }
        {
          assertion =
            hasPrefix "/var/lib/nixito/pool" cfg.upperDir && hasPrefix "/var/lib/nixito/pool" cfg.workDir;
          message = "server.nixPool upperDir and workDir must live on the /var/lib/nixito/pool dataset";
        }
        {
          assertion = (cfg.package.pname or "") != "lix";
          message = "server.nixPool requires CppNix (local-overlay-store is not implemented by Lix)";
        }
        {
          assertion = cfg.signing.poolPublicKey != "";
          message = "server.nixPool.signing.poolPublicKey must be set";
        }
      ];

      sops.secrets = {
        ${cfg.signing.poolKeySecret} = {
          owner = "root";
          group = "root";
          mode = "0400";
          restartUnits = [ "nix-pool-daemon.service" ];
        };
      }
      // optionalAttrs (cfg.signing.hostKeySecret != null) {
        ${cfg.signing.hostKeySecret} = {
          owner = "root";
          group = "root";
          mode = "0400";
          restartUnits = [ "nix-daemon.service" ];
        };
      };

      nix.settings = {
        trusted-public-keys = [ cfg.signing.poolPublicKey ];
        secret-key-files = optional (hostKeyPath != null) hostKeyPath;
      };

      environment.etc."nixito/pool/nix.conf" = {
        source = nixConfFile;
        mode = "0444";
      };

      systemd.tmpfiles.rules = [
        "d /var/lib/nixito/pool 0755 root root -"
        "d ${cfg.stateDir} 0755 root root -"
        "d ${cfg.stateDir}/daemon-socket 0755 root root -"
        "d ${cfg.stateDir}/gcroots 0755 root root -"
        "d ${cfg.stateDir}/gcroots/incus 0755 root root -"
        "d ${cfg.logDir} 0755 root root -"
        "d ${cfg.upperDir} 0755 root root -"
        "d ${cfg.workDir} 0755 root root -"
        "d /run/nixito/base 0755 root root -"
        "d ${cfg.lower.mountRoot} 0755 root root -"
        "d ${lowerMount} 0755 root root -"
        "d ${cfg.storeRoot}/nix 0755 root root -"
        "d ${storeMount} 0755 root root -"
      ];

      environment.systemPackages = [
        baseSnapshot
        baseMount
        baseUnmount
        overlayMount
        overlayUnmount
        remountHook
        publish
        promote
        pin
        ctl
        health
      ];

      systemd.services.nix-pool-base-snapshot = {
        description = "Select or bootstrap the read-only ZFS base snapshot for the Nix pool";
        wantedBy = [ "multi-user.target" ];
        after = [
          "zfs-mount.service"
          "local-fs.target"
        ];
        requires = [ "zfs-mount.service" ];
        unitConfig.RequiresMountsFor = [
          "/nix"
          "/var/lib/nixito/pool"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${baseSnapshot}/bin/nix-pool-base-snapshot";
        };
      };

      systemd.services.nix-pool-base-mount = {
        description = "Mount the selected read-only ZFS base snapshot for the Nix pool";
        wantedBy = [ "multi-user.target" ];
        after = [
          "nix-pool-base-snapshot.service"
          "zfs-mount.service"
        ];
        requires = [ "nix-pool-base-snapshot.service" ];
        before = [
          "nix-pool-mount.service"
          "incus.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${baseMount}/bin/nix-pool-base-mount";
          ExecStop = "${baseUnmount}/bin/nix-pool-base-unmount";
        };
      };

      systemd.services.nix-pool-mount = {
        description = "Mount the shared local-overlay Nix store for Incus containers";
        wantedBy = [ "multi-user.target" ];
        after = [ "nix-pool-base-mount.service" ];
        requires = [ "nix-pool-base-mount.service" ];
        before = [
          "nix-pool-daemon.service"
          "incus.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${overlayMount}/bin/nix-pool-mount";
          ExecStop = "${overlayUnmount}/bin/nix-pool-unmount";
        };
      };

      systemd.services.nix-pool-daemon = {
        description = "Nix daemon owning the shared Incus local-overlay store";
        wantedBy = [ "multi-user.target" ];
        after = [
          "nix-pool-mount.service"
          "nix-pool-base-mount.service"
        ];
        requires = [ "nix-pool-mount.service" ];
        before = [ "incus.service" ];
        restartTriggers = [ nixConfFile ];
        environment = {
          NIX_CONF_DIR = "/etc/nixito/pool";
          NIX_STATE_DIR = cfg.stateDir;
          NIX_DAEMON_SOCKET_PATH = socketPath;
        };
        serviceConfig = {
          ExecStart = "${poolNix} daemon";
          Restart = "on-failure";
          RestartSec = 2;
          LimitNOFILE = 1048576;
          Delegate = true;
        };
      };

      systemd.services.incus = {
        after = [
          "nix-pool-mount.service"
          "nix-pool-daemon.service"
        ];
        wants = [
          "nix-pool-mount.service"
          "nix-pool-daemon.service"
        ];
      };
    }

    (mkIf cfg.gc.enable {
      systemd.services.nix-pool-gc = {
        description = "Garbage collect the shared Incus Nix store pool";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${ctl}/bin/nix-pool-ctl gc";
        };
      };

      systemd.timers.nix-pool-gc = {
        wantedBy = [ "timers.target" ];
        timerConfig.OnCalendar = cfg.gc.schedule;
        timerConfig.Persistent = true;
      };
    })

    (mkIf cfg.health.enable {
      systemd.services.nix-pool-health = {
        description = "Export shared Nix pool health metrics";
        wantedBy = [ "multi-user.target" ];
        after = [ "nix-pool-daemon.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${health}/bin/nix-pool-health";
        };
      };

      systemd.timers.nix-pool-health = {
        wantedBy = [ "timers.target" ];
        timerConfig.OnCalendar = "*-*-* *:*:00";
        timerConfig.Persistent = false;
      };
    })
  ]);
}
