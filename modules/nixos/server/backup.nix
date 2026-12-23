{
  config,
  lib,
  ...
}:
let
  inherit (lib)
    attrNames
    concatStringsSep
    filter
    mapAttrs
    mkEnableOption
    mkIf
    mkOption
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
  };

  config = mkIf cfg.enable {
    server.backup.policies = mapAttrs (_: _: { }) defaultPolicies;

    assertions = [
      {
        assertion = unknownPolicies == [ ];
        message =
          "server.backup: host.persistence entries reference unknown backup policies: "
          + concatStringsSep ", " unknownPolicies
          + ". Declared policies: "
          + concatStringsSep ", " (attrNames cfg.policies);
      }
    ];
  };
}
