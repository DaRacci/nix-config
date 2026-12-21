{
  config,
  lib,
}:
let
  inherit (lib)
    mapAttrs
    optionalAttrs
    ;

  cfg = config.hardware.storage;
  rootCfg = cfg.root;

  defaultOptions = {
    compression = "zstd";
    atime = "off";
    xattr = "sa";
    acltype = "posixacl";
  };

  mkDataset = ds: {
    type = "zfs_fs";
    mountpoint = ds.mountpoint;
    options = defaultOptions // ds.options;
  };
in
{
  type = "zpool";
  options = {
    ashift = "12";
    autotrim = "on";
  };
  rootFsOptions = defaultOptions // {
    canmount = "off";
  };
  datasets = {
    root = {
      type = "zfs_fs";
      mountpoint = "/";
      options = defaultOptions;
    };
    nix = {
      type = "zfs_fs";
      mountpoint = "/nix";
      options = defaultOptions;
    };
  }
  // optionalAttrs cfg.withImpermanence {
    persist = {
      type = "zfs_fs";
      mountpoint = "/persist";
      options = defaultOptions;
    };
    "persist/home" = {
      type = "zfs_fs";
      mountpoint = "/persist/home";
      options = defaultOptions;
    };
    "persist/var/log" = {
      type = "zfs_fs";
      mountpoint = "/persist/var/log";
      options = defaultOptions;
    };
  }
  // mapAttrs (_: mkDataset) rootCfg.zfs.datasets;
}
