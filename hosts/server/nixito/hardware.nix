{
  inputs,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    mkForce
    ;
in
{
  imports = [
    inputs.nixos-hardware.nixosModules.common-cpu-amd
    inputs.nixos-hardware.nixosModules.common-pc-ssd
  ];

  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    systemd.enable = true;
  };

  proxmoxLXC.enable = mkForce false;
  host.device.isVirtual = false;

  hardware = {
    cpu.amd.updateMicrocode = true;

    facter = {
      enable = true;
      detected.dhcp.enable = false;
    };

    graphics.reduceMesa = false;

    storage = {
      enable = true;
      maintenance.enable = true;

      root = {
        enableLuks = true;
        fsType = "zfs";
        facter.serial = "50026B7686109D4B";
        label = "root";
        zfs = {
          poolName = "rpool";
          datasets = {
            nixpool.mountpoint = "/var/lib/nixito/pool";
          };
        };
      };
    };
  };
}
