{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (builtins)
    attrValues
    match
    toJSON
    ;
  inherit (lib)
    all
    attrNames
    cli
    concatStringsSep
    filter
    getExe
    listToAttrs
    literalExpression
    mapAttrs
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    nameValuePair
    optionalAttrs
    types
    unique
    ;
  inherit (types)
    attrsOf
    bool
    enum
    int
    listOf
    nullOr
    str
    submodule
    ;

  cfg = config.server.backup;

  defaultPolicies = {
    critical = {
      schedule = "hourly";
      keep = {
        hourly = 48;
        daily = 30;
        weekly = 0;
        monthly = 12;
      };
    };
    standard = {
      schedule = "daily";
      keep = {
        hourly = 0;
        daily = 14;
        weekly = 8;
        monthly = 6;
      };
    };
    bulk = {
      schedule = "weekly";
      keep = {
        hourly = 0;
        daily = 0;
        weekly = 4;
        monthly = 3;
      };
    };
    none = {
      enable = false;
    };
  };

  defaultSchedule = "daily";
  defaultKeep = {
    hourly = 0;
    daily = 0;
    weekly = 0;
    monthly = 0;
  };

  mkPolicy =
    { name, ... }:
    let
      defaults = defaultPolicies.${name} or { };
      keepDefaults = defaults.keep or defaultKeep;
    in
    {
      options = {
        enable = mkOption {
          type = bool;
          default = defaults.enable or true;
          description = ''
            Whether this policy produces backups.
          '';
        };

        schedule = mkOption {
          type = str;
          default = defaults.schedule or defaultSchedule;
          description = ''
            Systemd calendar expression at which this policy runs.
          '';
        };

        keep.hourly = mkOption {
          type = int;
          default = keepDefaults.hourly;
          description = ''
            Number of hourly restore points to keep.
          '';
        };

        keep.daily = mkOption {
          type = int;
          default = keepDefaults.daily;
          description = ''
            Number of daily restore points to keep.
          '';
        };

        keep.weekly = mkOption {
          type = int;
          default = keepDefaults.weekly;
          description = ''
            Number of weekly restore points to keep.
          '';
        };

        keep.monthly = mkOption {
          type = int;
          default = keepDefaults.monthly;
          description = ''
            Number of monthly restore points to keep.
          '';
        };
      };
    };

  entryType = submodule {
    options = {
      path = mkOption {
        type = str;
        description = "Absolute path of the persisted file or directory.";
      };
      kind = mkOption {
        type = enum [
          "directory"
          "file"
        ];
        description = "Whether the entry is a directory or a file.";
      };
      policy = mkOption {
        type = str;
        description = "Backup policy name for the entry.";
      };
      consistency = mkOption {
        type = enum [
          "snapshot"
          "freeze"
          "hook"
        ];
        description = "Consistency mode for a backup of the entry.";
      };
      stopServices = mkOption {
        type = listOf str;
        default = [ ];
        description = "Systemd units stopped around a hook-mode snapshot.";
      };
      preSnapshot = mkOption {
        type = nullOr str;
        default = null;
        description = "Shell command run before a hook-mode snapshot.";
      };
      postSnapshot = mkOption {
        type = nullOr str;
        default = null;
        description = "Shell command run after a hook-mode snapshot.";
      };
      restoreGroup = mkOption {
        type = nullOr str;
        default = null;
        description = "Restore group this entry belongs to, or null for a standalone path.";
      };
    };
  };

  hostEntries = config.host.persistence.entries;

  usedPolicies = unique (map (entry: entry.backup) hostEntries);

  unknownPolicies = filter (name: !(cfg.policies ? ${name})) usedPolicies;

  secretPath =
    name:
    if name == null then
      null
    else if config ? sops && config.sops ? secrets && config.sops.secrets ? ${name} then
      config.sops.secrets.${name}.path
    else
      null;

  entriesFor = name: filter (entry: entry.policy == name) cfg.entries;

  activePolicies = filter (name: cfg.policies.${name}.enable && entriesFor name != [ ]) (
    attrNames cfg.policies
  );

  keepTotal = keep: keep.hourly + keep.daily + keep.weekly + keep.monthly;

  planFor = name: {
    mode = "backup";
    policy = name;
    repository = cfg.rustic.repository;
    password_file = secretPath cfg.rustic.passwordSecret;
    env_files = mapAttrs (_: secretPath) cfg.rustic.environmentSecrets;
    cache_dir = cfg.rustic.cacheDir;
    staging_root = cfg.rustic.stagingRoot;
    persistence_root = config.host.persistence.root;
    declared_paths = map (entry: entry.path) hostEntries;
    keep = cfg.policies.${name}.keep;
    textfile_path = "${config.server.monitoring.exporters.node.textfileDir}/backup-${name}.prom";
    entries = map (entry: {
      inherit (entry)
        path
        kind
        consistency
        stopServices
        preSnapshot
        postSnapshot
        restoreGroup
        ;
    }) (entriesFor name);
  };

  prunePlan = {
    mode = "prune";
    repository = cfg.rustic.repository;
    password_file = secretPath cfg.rustic.passwordSecret;
    env_files = mapAttrs (_: secretPath) cfg.rustic.environmentSecrets;
    cache_dir = cfg.rustic.cacheDir;
    staging_root = cfg.rustic.stagingRoot;
    args = [
      "prune"
    ]
    ++ (cli.toCommandLineGNU { explicitBool = true; } {
      max-unused = cfg.rustic.prune.maxUnused;
      repack-cacheable-only = cfg.rustic.prune.repackCacheableOnly;
    });
  };
in
{
  options.server.backup = {
    enable = mkEnableOption "backup policy resolution for this server" // {
      default = true;
    };

    policies = mkOption {
      type = attrsOf (submodule mkPolicy);
      default = { };
      description = ''
        Backup policies available to `host.persistence` entries, keyed by name.

        The default set is `critical`, `standard`, `bulk` and `none`.
        A host can override any field of a default policy or add a new policy name.
      '';
    };

    entries = mkOption {
      type = listOf entryType;
      readOnly = true;
      default =
        if cfg.enable then
          map (entry: {
            inherit (entry)
              path
              kind
              consistency
              stopServices
              preSnapshot
              postSnapshot
              restoreGroup
              ;
            policy = entry.backup;
          }) hostEntries
        else
          [ ];
      defaultText = literalExpression ''
        if config.server.backup.enable then
          map (entry: {
            inherit (entry)
              path
              kind
              consistency
              stopServices
              preSnapshot
              postSnapshot
              restoreGroup
              ;
            policy = entry.backup;
          }) config.host.persistence.entries
        else
          [ ]
      '';
      description = ''
        Persisted paths on this host with their resolved backup policy.
      '';
    };

    rustic = {
      enable = mkEnableOption "rustic backup runner on this server";

      repository = mkOption {
        type = nullOr str;
        default = null;
        description = ''
          Rustic repository location passed to `--repository`.
        '';
      };

      passwordSecret = mkOption {
        type = nullOr str;
        default = null;
        description = ''
          Name of the sops secret holding the repository password.
        '';
      };

      environmentSecrets = mkOption {
        type = attrsOf str;
        default = { };
        description = ''
          Environment variables for rustic, mapped from variable name to sops secret name.
          Use this for repository backend credentials such as S3 access keys.
        '';
      };

      cacheDir = mkOption {
        type = str;
        default = "/var/cache/backup/rustic";
        description = ''
          Rustic cache directory.
        '';
      };

      stagingRoot = mkOption {
        type = str;
        default = "/run/backup";
        description = ''
          Root for per-run snapshot mounts and stable staging paths.
        '';
      };

      prune = {
        enable = mkOption {
          type = bool;
          default = true;
          description = ''
            Run `rustic prune` on a timer.
          '';
        };

        schedule = mkOption {
          type = str;
          default = "weekly";
          description = ''
            Systemd calendar expression for prune runs.
          '';
        };

        maxUnused = mkOption {
          type = str;
          default = "unlimited";
          description = ''
            Passed to `rustic prune --max-unused`.
          '';
        };

        repackCacheableOnly = mkOption {
          type = bool;
          default = true;
          description = ''
            Passed to `rustic prune --repack-cacheable-only`.
          '';
        };
      };
    };
  };

  config = mkMerge [
    (mkIf cfg.enable {
      server.backup.policies = mapAttrs (_: _: { }) defaultPolicies;

      assertions = [
        {
          assertion = unknownPolicies == [ ];
          message = ''
            `server.backup` `host.persistence` entries reference unknown backup policies:
            ''\t${concatStringsSep "\n\t" unknownPolicies}
            Declared policies:
            ''\t${concatStringsSep "\n\t" (attrNames cfg.policies)};
          '';
        }
        {
          assertion = all (name: match "[A-Za-z0-9]([A-Za-z0-9_-]*[A-Za-z0-9])?" name != null) (
            attrNames cfg.policies
          );
          message = "server.backup.policies: policy names must start and end with a letter or digit and contain only letters, digits, underscores and dashes";
        }
        {
          assertion = !(cfg.policies ? prune);
          message = "server.backup.policies: `prune` is reserved for the backup-prune unit";
        }
        {
          assertion = !cfg.rustic.enable || match "/(var/)?run/[^/].*" cfg.rustic.stagingRoot != null;
          message = "server.backup.rustic.stagingRoot must be a dedicated directory under /run or /var/run";
        }
        {
          assertion =
            !cfg.rustic.enable
            || (
              cfg.rustic.repository != null
              && cfg.rustic.passwordSecret != null
              && secretPath cfg.rustic.passwordSecret != null
              && all (name: secretPath name != null) (attrValues cfg.rustic.environmentSecrets)
            );
          message = "server.backup.rustic: repository, passwordSecret and every environmentSecrets value must reference a declared sops secret";
        }
        {
          assertion =
            !cfg.rustic.enable || all (name: keepTotal cfg.policies.${name}.keep > 0) activePolicies;
          message = "server.backup.policies: every enabled policy with entries needs at least one positive keep count";
        }
      ];
    })

    (mkIf (cfg.enable && cfg.rustic.enable) {
      systemd.services =
        listToAttrs (
          map (
            name:
            nameValuePair "backup-${name}" {
              description = "Rustic backup policy ${name}";
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              serviceConfig = {
                Type = "oneshot";
                ExecStart = "${getExe pkgs.backup-runner} ${pkgs.writeText "backup-${name}-plan.json" (toJSON (planFor name))}";
              };
            }
          ) activePolicies
        )
        // (
          let
            pruneEnabled = cfg.rustic.prune.enable && activePolicies != [ ];
          in
          optionalAttrs pruneEnabled {
            backup-prune = {
              description = "Prune the rustic backup repository";
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              serviceConfig = {
                Type = "oneshot";
                ExecStart = "${getExe pkgs.backup-runner} ${pkgs.writeText "backup-prune-plan.json" (toJSON prunePlan)}";
              };
            };
          }
        );

      systemd.timers =
        listToAttrs (
          map (
            name:
            nameValuePair "backup-${name}" {
              description = "Timer for rustic backup policy ${name}";
              wantedBy = [ "timers.target" ];
              timerConfig = {
                OnCalendar = cfg.policies.${name}.schedule;
                Persistent = true;
                RandomizedDelaySec = "5m";
              };
            }
          ) activePolicies
        )
        // (
          let
            pruneEnabled = cfg.rustic.prune.enable && activePolicies != [ ];
          in
          optionalAttrs pruneEnabled {
            backup-prune = {
              description = "Timer for rustic repository prune";
              wantedBy = [ "timers.target" ];
              timerConfig = {
                OnCalendar = cfg.rustic.prune.schedule;
                Persistent = true;
                RandomizedDelaySec = "15m";
              };
            };
          }
        );
    })
  ];
}
