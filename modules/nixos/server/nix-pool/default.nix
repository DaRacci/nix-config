{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (builtins)
    attrValues
    ;
  inherit (lib)
    cli
    concatStringsSep
    escapeURL
    generators
    getExe
    hasPrefix
    mkIf
    mkMerge
    optional
    optionalAttrs
    ;

  cfg = config.server.nixPool;

  storeMount = "${cfg.storeRoot}/nix/store";
  lowerMount = "${cfg.lower.mountRoot}/nix";
  socketPath = "${cfg.stateDir}/daemon-socket/socket";
  zfsPkg = config.boot.zfs.package;
  poolNix = getExe cfg.package;
  poolKeyPath = config.sops.secrets.${cfg.signing.poolKeySecret}.path;
  hostKeyPath =
    if cfg.signing.hostKeySecret != null then
      config.sops.secrets.${cfg.signing.hostKeySecret}.path
    else
      null;

  nixPoolScripts = pkgs.callPackage "${self}/pkgs/nix-pool" {
    inherit (cfg) stateDir upperDir workDir;
    inherit storeMount lowerMount hostKeyPath;
    dataset = cfg.lower.dataset;
    snapshotPrefix = cfg.lower.snapshotPrefix;
    incusProfileName = cfg.incus.profileName;
    zfsPackage = zfsPkg;
    hostNixPackage = config.nix.package;
    poolNixPackage = cfg.package;
    incusPackage = config.virtualisation.incus.package;
    systemdPackage = config.systemd.package;
  };

  baseSnapshot = nixPoolScripts.nix-pool-base-snapshot;
  baseMount = nixPoolScripts.nix-pool-base-mount;
  baseUnmount = nixPoolScripts.nix-pool-base-unmount;
  overlayMount = nixPoolScripts.nix-pool-mount;
  overlayUnmount = nixPoolScripts.nix-pool-unmount;
  remountHook = nixPoolScripts.nix-pool-remount-hook;
  ctl = nixPoolScripts.nix-pool-ctl;
  health = nixPoolScripts.nix-pool-health;

  plainOptionsFormat = optionName: {
    option = "${optionName}";
    sep = "=";
    explicitBool = true;
  };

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
    extra-experimental-features = concatStringsSep " " [
      "nix-command"
      "flakes"
      "local-overlay-store"
      "read-only-local-store"
    ];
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

      environment.systemPackages = attrValues (
        removeAttrs nixPoolScripts [
          "override"
          "overrideDerivation"
        ]
      );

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
          ExecStart = getExe baseSnapshot;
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
          ExecStart = getExe baseMount;
          ExecStop = getExe baseUnmount;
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
          ExecStart = getExe overlayMount;
          ExecStop = getExe overlayUnmount;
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
          ExecStart = "${getExe ctl} gc";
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
          ExecStart = getExe health;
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
