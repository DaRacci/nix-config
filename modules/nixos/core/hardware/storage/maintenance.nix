{
  config,
  lib,
  ...
}:
let
  cfg = config.hardware.storage;

  inherit (builtins) attrNames;
  inherit (lib) mkEnableOption mkIf mkMerge;
in
{
  options.hardware.storage.maintenance = {
    enable = mkEnableOption "storage device maintenance";
  };

  config = mkIf cfg.maintenance.enable (mkMerge [
    (mkIf (cfg.root.fsType == "btrfs") {
      services.btrfs.autoScrub = {
        enable = true;
        fileSystems =
          attrNames
            config.disko.devices.disk.${cfg.root.name}.content.partitions.root.content.subvolumes;
        interval = "Wed *-*-* 02:00:00";
      };
    })

    (mkIf (cfg.root.fsType == "zfs") {
      services.zfs = {
        autoScrub = {
          enable = true;
          pools = [ cfg.root.zfs.poolName ];
          interval = "Wed *-*-* 02:00:00";
        };
        expandOnBoot = mkIf (!cfg.root.enableLuks) [ cfg.root.zfs.poolName ];
      };
    })
  ]);
}
