{
  config,
  lib,
  ...
}:
let
  inherit (builtins)
    hashString
    substring
    ;
  inherit (lib)
    findFirst
    hasPrefix
    literalExpression
    mkDefault
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    types
    ;
  inherit (types)
    attrsOf
    bool
    enum
    int
    nullOr
    str
    submodule
    ;

  cfg = config.hardware.storage;

  rootFacter = cfg.root.facter;
  facterDisks = config.hardware.facter.report.hardware.disk or [ ];
  rootDisk =
    if rootFacter == null then
      null
    else
      findFirst (
        disk:
        (rootFacter.model == null || (disk.model or null) == rootFacter.model)
        && (rootFacter.serial == null || (disk.serial or null) == rootFacter.serial)
      ) null facterDisks;
  rootDevPath =
    if rootFacter == null then
      null
    else if rootDisk == null then
      throw "hardware.storage.root.facter did not match any disk in hardware.facter.report"
    else
      findFirst (name: hasPrefix "/dev/disk/by-id/" name)
        (throw "hardware.storage.root.facter matched a disk without a /dev/disk/by-id name")
        (rootDisk.unix_device_names or [ ]);
in
{
  imports = [
    ./ephemeral.nix
    ./maintenance.nix
  ];

  options.hardware.storage = {
    enable = mkEnableOption "storage management";

    root = mkOption {
      default = { };
      type = submodule {
        options = {
          enableLuks = mkEnableOption "LUKS encryption";

          fsType = mkOption {
            type = enum [
              "btrfs"
              "zfs"
            ];
            default = "btrfs";
            description = ''
              Filesystem layout to create in the root partition or LUKS container.
            '';
          };

          zfs = mkOption {
            default = { };
            description = ''
              ZFS pool configuration used when `root.fsType = "zfs"`.
            '';
            type = submodule {
              options = {
                poolName = mkOption {
                  type = str;
                  default = "rpool";
                  description = ''
                    Name of the ZFS pool created on the root partition or LUKS container.
                  '';
                };

                datasets = mkOption {
                  type = attrsOf (submodule {
                    options = {
                      mountpoint = mkOption {
                        type = str;
                        description = ''
                          Mountpoint of the dataset below the pool root.
                        '';
                      };

                      options = mkOption {
                        type = attrsOf str;
                        default = { };
                        description = ''
                          Extra ZFS dataset properties.
                          These merge over the module's default dataset properties.
                        '';
                      };
                    };
                  });
                  default = { };
                  description = ''
                    Additional ZFS datasets to create below the pool root,
                    keyed by dataset name relative to the pool.
                  '';
                };
              };
            };
          };

          label = mkOption {
            type = str;
            default = "root";
            description = ''
              The label of the root partition.
            '';
          };

          name = mkOption {
            type = str;
            description = ''
              The name of the root device for usage within disko.
            '';
          };

          devPath = mkOption {
            type = str;
            default = rootDevPath;
            defaultText = literalExpression "the /dev/disk/by-id name from hardware.facter.report";
            description = ''
              The path to the device to use as the root device.

              Defaults to the matching disk's `/dev/disk/by-id` name when `facter` is set.
            '';
          };

          facter = mkOption {
            default = null;
            type = nullOr (submodule {
              options = {
                model = mkOption {
                  type = nullOr str;
                  default = null;
                  description = "Disk model to match in hardware.facter.report.";
                };

                serial = mkOption {
                  type = nullOr str;
                  default = null;
                  description = "Disk serial to match in hardware.facter.report.";
                };
              };
            });
            description = ''
              Select the root disk from hardware.facter.report by model and/or serial.
              When set, `devPath` defaults to the matching disk's `/dev/disk/by-id` path.
            '';
          };

          physicalSwap = mkOption {
            default = { };
            type = submodule {
              options = {
                enable = mkEnableOption "physical swap";
                size = mkOption {
                  type = int;
                  default = 2;
                  description = ''
                    The size of the swap partition in GiB.
                  '';
                };
              };
            };
          };
        };
      };
    };

    withImpermanence = mkOption {
      type = bool;
    };
  };

  config = mkMerge [
    {
      hardware.storage = {
        root.name = config.networking.hostName;

        withImpermanence =
          config.environment.persistence ? "/persist" && config.environment.persistence."/persist".enable;
      };
    }

    (mkIf cfg.enable {
      disko.devices = {
        disk."${cfg.root.name}" = {
          type = "disk";
          device = cfg.root.devPath;
          content = {
            type = "gpt";
            partitions = {
              ESP = import ./partitions/esp.nix;

              root = mkIf (!cfg.root.enableLuks) {
                size = "100%";
                inherit (cfg.root) label;
                content =
                  if cfg.root.fsType == "zfs" then
                    {
                      type = "zfs";
                      pool = cfg.root.zfs.poolName;
                    }
                  else
                    import ./partitions/btrfs.nix { inherit config lib; };
              };

              luks = mkIf cfg.root.enableLuks {
                size = "100%";
                inherit (cfg.root) label;
                content = import ./partitions/luks.nix { inherit config lib; };
              };
            };
          };
        };

        zpool = mkIf (cfg.root.fsType == "zfs") {
          "${cfg.root.zfs.poolName}" = import ./partitions/zfs.nix { inherit config lib; };
        };
      };

      assertions = [
        {
          assertion = !(cfg.root.fsType == "zfs" && cfg.root.ephemeral.enable);
          message = "hardware.storage.root.ephemeral is not supported with fsType = \"zfs\"";
        }
      ];

      boot = mkIf (cfg.root.fsType == "zfs") {
        zfs.forceImportRoot = mkDefault false;

        initrd.systemd.services = mkIf cfg.root.enableLuks {
          "zfs-import-${cfg.root.zfs.poolName}" = {
            wants = [ "cryptsetup.target" ];
            after = [ "cryptsetup.target" ];
          };
        };
      };

      networking.hostId = mkIf (cfg.root.fsType == "zfs") (
        mkDefault (substring 0 8 (hashString "sha256" config.networking.hostName))
      );

      fileSystems = {
        "/persist" = mkIf cfg.withImpermanence { neededForBoot = true; };
        "/nix".neededForBoot = true;
      };
    })
  ];
}
