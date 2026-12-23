{
  inputs,
  config,
  lib,
  importExternals ? true,
  ...
}:
let
  inherit (builtins)
    length
    ;
  inherit (lib)
    any
    attrNames
    concatLines
    concatStringsSep
    filter
    filterAttrs
    groupBy
    mapAttrs
    mapAttrsToList
    mkDefault
    mkEnableOption
    mkIf
    mkOption
    nameValuePair
    optional
    optionalString
    types
    unique
    ;
  inherit (types)
    str
    bool
    listOf
    coercedTo
    path
    nullOr
    submodule
    enum
    ;
  cfg = config.host.persistence;

  defaultPerms = {
    mode = "0755";
    user = "root";
    group = "root";
  };

  commonOpts = {
    options = {
      persistentStoragePath = mkOption {
        type = path;
        default = cfg.root;
        defaultText = "environment.persistence.‹name›.persistentStoragePath";
        description = ''
          The path to persistent storage where the real
          file or directory should be stored.
        '';
      };
      home = mkOption {
        type = nullOr path;
        default = null;
        internal = true;
        description = ''
          The path to the home directory the file is
          placed within.
        '';
      };
    };
  };

  dirPermsOpts = {
    user = mkOption {
      type = str;
      description = ''
        If the directory doesn't exist in persistent
        storage it will be created and owned by the user
        specified by this option.
      '';
    };
    group = mkOption {
      type = str;
      description = ''
        If the directory doesn't exist in persistent
        storage it will be created and owned by the
        group specified by this option.
      '';
    };
    mode = mkOption {
      type = str;
      example = "0700";
      description = ''
        If the directory doesn't exist in persistent
        storage it will be created with the mode
        specified by this option.
      '';
    };
  };

  fileOpts = {
    options = {
      file = mkOption {
        type = str;
        description = ''
          The path to the file.
        '';
      };
      parentDirectory =
        commonOpts.options
        // mapAttrs (
          _: x: if x._type or null == "option" then x // { internal = true; } else x
        ) dirOpts.options;
      filePath = mkOption {
        type = path;
        internal = true;
      };
    };
  };

  dirOpts = {
    options = {
      directory = mkOption {
        type = str;
        description = ''
          The path to the directory.
        '';
      };
      hideMount = mkOption {
        type = bool;
        default = true;
        defaultText = "environment.persistence.‹name›.hideMounts";
        example = true;
        description = ''
          Whether to hide bind mounts from showing up as
          mounted drives.
        '';
      };
      # Save the default permissions at the level the
      # directory resides. This used when creating its
      # parent directories, giving them reasonable
      # default permissions unaffected by the
      # directory's own.
      defaultPerms = mapAttrs (_: x: x // { internal = true; }) dirPermsOpts;
      dirPath = mkOption {
        type = path;
        internal = true;
      };
    }
    // dirPermsOpts;
  };

  backupOpts = {
    options = {
      backup = mkOption {
        type = str;
        description = ''
          Name of the backup policy that protects this path.

          Policies are declared in `server.backup.policies`. Use `"none"` for state that
          is kept only because recomputing or redownloading it is expensive.
        '';
      };

      consistency = mkOption {
        type = enum [
          "snapshot"
          "freeze"
          "hook"
        ];
        default = "snapshot";
        description = ''
          How a backup run captures this path while the service is running.

          `snapshot` takes a crash-consistent snapshot, `freeze` runs `fsfreeze` around it,
          and `hook` runs `stopServices` and `preSnapshot` before it and restores them after.
        '';
      };

      stopServices = mkOption {
        type = listOf str;
        default = [ ];
        description = ''
          Systemd units to stop before the snapshot and start again after it.
        '';
      };

      preSnapshot = mkOption {
        type = nullOr str;
        default = null;
        description = ''
          Shell command that prepares the application state for the snapshot.
        '';
      };

      postSnapshot = mkOption {
        type = nullOr str;
        default = null;
        description = ''
          Shell command that runs after the snapshot, whether or not it succeeded.
        '';
      };

      restoreGroup = mkOption {
        type = nullOr str;
        default = null;
        description = ''
          Restore group this path belongs to.

          Paths in one group are captured in the same backup snapshot and restored from the
          same point in time. A null value makes the path its own group.
        '';
      };
    };
  };

  entriesOpt = listOf (submodule {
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
      backup = mkOption {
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
  });

  impermanenceDirFields = [
    "directory"
    "persistentStoragePath"
    "hideMount"
    "user"
    "group"
    "mode"
    "defaultPerms"
    "dirPath"
    "home"
  ];

  impermanenceFileFields = [
    "file"
    "persistentStoragePath"
    "parentDirectory"
    "filePath"
    "home"
  ];

  toImpermanenceDir = entry: lib.intersectAttrs (lib.genAttrs impermanenceDirFields (_: null)) entry;

  toImpermanenceFile =
    entry: lib.intersectAttrs (lib.genAttrs impermanenceFileFields (_: null)) entry;

  builtinEntry =
    entry:
    {
      consistency = "snapshot";
      stopServices = [ ];
      preSnapshot = null;
      postSnapshot = null;
      restoreGroup = null;
    }
    // entry;

  builtinDirectories = map builtinEntry [
    {
      directory = "/var/lib/systemd";
      backup = "none";
    }
    {
      directory = "/var/lib/nixos";
      backup = "none";
    }
    {
      directory = "/var/log";
      backup = "none";
    }
    {
      directory = "/etc/NetworkManager/system-connections";
      backup = "standard";
    }
  ];

  builtinFiles = map builtinEntry [
    {
      file = "/etc/machine-id";
      backup = "standard";
    }
    {
      file = "/etc/nix/id_rsa";
      backup = "critical";
      parentDirectory = {
        mode = "u=rwx,g=rx,o=rx";
      };
    }
  ];

  allDirectories = builtinDirectories ++ cfg.directories;
  allFiles = builtinFiles ++ cfg.files;

  rootFile = submodule [
    commonOpts
    fileOpts
    backupOpts
    (
      { config, ... }:
      {
        parentDirectory = mkDefault (
          defaultPerms
          // rec {
            directory = dirOf config.file;
            dirPath = directory;
            inherit (config) persistentStoragePath;
            inherit defaultPerms;
          }
        );
        filePath = mkDefault config.file;
      }
    )
  ];

  rootDir = submodule (
    [
      commonOpts
      dirOpts
      backupOpts
      (
        { config, ... }:
        {
          defaultPerms = mkDefault defaultPerms;
          dirPath = mkDefault config.directory;
        }
      )
    ]
    ++ (mapAttrsToList (n: v: { ${n} = mkDefault v; }) defaultPerms)
  );

  isValidHook =
    entry:
    let
      hasCommand = entry.stopServices != [ ] || entry.preSnapshot != null;
    in
    if entry.consistency == "hook" then hasCommand else !hasCommand && entry.postSnapshot == null;

  invalidHookDirs = map (entry: entry.directory) (filter (entry: !isValidHook entry) allDirectories);
  invalidHookFiles = map (entry: entry.file) (filter (entry: !isValidHook entry) allFiles);

  resolvedEntries =
    (map (entry: {
      path = entry.directory;
      kind = "directory";
      inherit (entry)
        backup
        consistency
        stopServices
        preSnapshot
        postSnapshot
        restoreGroup
        ;
    }) allDirectories)
    ++ (map (entry: {
      path = entry.file;
      kind = "file";
      inherit (entry)
        backup
        consistency
        stopServices
        preSnapshot
        postSnapshot
        restoreGroup
        ;
    }) allFiles);

  restoreGroups = groupBy (entry: entry.restoreGroup) (
    filter (entry: entry.restoreGroup != null) resolvedEntries
  );

  noneRestoreGroups = attrNames (
    filterAttrs (_: entries: any (entry: entry.backup == "none") entries) restoreGroups
  );

  mixedRestoreGroups = attrNames (
    filterAttrs (_: entries: length (unique (map (entry: entry.backup) entries)) > 1) restoreGroups
  );
in
{
  options.host.persistence = {
    enable = mkEnableOption "Enable persistence for the host";

    root = mkOption {
      type = str;
      default = "/persist";
      readOnly = true;
      description = ''
        The root directory for the host's persistent state.
      '';
    };

    files = mkOption {
      type = listOf (coercedTo str (f: { file = f; }) rootFile);
      default = [ ];
      example = [
        {
          file = "/etc/machine-id";
          backup = "standard";
        }
        {
          file = "/etc/nix/id_rsa";
          backup = "critical";
        }
      ];
      description = ''
        Files that should be stored in persistent storage.
      '';
    };

    directories = mkOption {
      type = listOf (coercedTo str (d: { directory = d; }) rootDir);
      default = [ ];
      example = [
        {
          directory = "/var/log";
          backup = "none";
        }
        {
          directory = "/var/lib/nixos";
          backup = "none";
        }
        {
          directory = "/var/lib/systemd/coredump";
          backup = "standard";
        }
        {
          directory = "/etc/NetworkManager/system-connections";
          backup = "standard";
        }
      ];
      description = ''
        Directories to bind mount to persistent storage.
      '';
    };

    entries = mkOption {
      type = entriesOpt;
      readOnly = true;
      default = if cfg.enable then resolvedEntries else [ ];
      description = ''
        Every persisted path with its backup metadata, including the built-in system paths.
      '';
    };
  };

  imports = optional importExternals inputs.impermanence.nixosModules.impermanence;

  config = mkIf cfg.enable {
    programs.fuse.userAllowOther = true;

    assertions = [
      {
        assertion = invalidHookDirs ++ invalidHookFiles == [ ];
        message = ''
          `host.persistence` entries with consistency = "hook" need stopServices or preSnapshot,
          and entries in other modes must leave those options empty:
          ''\t${concatStringsSep "\n\t" (invalidHookDirs ++ invalidHookFiles)}
        '';
      }
      {
        assertion = noneRestoreGroups == [ ];
        message = ''
          `host.persistence` entries in a restoreGroup need a backup policy other than "none":
          ''\t${concatStringsSep "\n\t" noneRestoreGroups}
        '';
      }
      {
        assertion = mixedRestoreGroups == [ ];
        message = ''
          `host.persistence` entries in one restoreGroup must share the same backup policy:
          ''\t${concatStringsSep "\n\t" mixedRestoreGroups}
        '';
      }
    ];

    system.activationScripts.persistent-dirs.text =
      let
        mkHomePersist =
          user:
          optionalString user.createHome ''
            mkdir -p /persist/${user.home}
            chown ${user.name}:${user.group} /persist/${user.home}
            chmod ${user.homeMode} /persist/${user.home}
          '';
        users = builtins.attrValues config.users.users;
      in
      concatLines (map mkHomePersist users);

    environment.persistence."/persist" = {
      hideMounts = true;

      directories = map toImpermanenceDir allDirectories;
      files = map toImpermanenceFile allFiles;

      users = lib.pipe (attrNames (config.home-manager.users or { })) [
        (filter (user: config.home-manager.users.${user}.user.files.persistence.enable))
        (map (
          user:
          nameValuePair user {
            inherit (config.home-manager.users.${user}.user.files.persistence) files directories;
          }
        ))
        lib.listToAttrs
      ];
    };

    # services.snapper.configs = mkIf (drive.format == "btrfs") (builtins.foldl' recursiveUpdate { }
    #   ([{
    #     persist = {
    #       SUBVOLUME = "/persist";
    #       TIMELINE_CREATE = true;
    #       TIMELINE_CLEANUP = true;
    #     };
    #   }] ++ map
    #     (user: {
    #       "${user.name}Home" = {
    #         SUBVOLUME = "${cfg.root}/home/${user.name}";
    #         TIMELINE_CREATE = true;
    #         TIMELINE_CLEANUP = true;
    #       };
    #     })
    #     (builtins.filter (user: user.createHome) (builtins.attrValues config.users.users))));
  };
}
