{
  inputs,
  pkgs,
  ...
}:
{
  imports = [
    inputs.nixos-hardware.nixosModules.common-cpu-amd
    inputs.nixos-hardware.nixosModules.common-cpu-amd-pstate
    inputs.nixos-hardware.nixosModules.common-pc-ssd

    inputs.ucodenix.nixosModules.default
  ];

  services.ucodenix = {
    enable = true;
    cpuModelId = "00B40F40";
  };

  hardware = {
    facter = {
      enable = true;

      detected.dhcp.enable = false;
      detected.graphics.amd.enable = false;
    };

    cooling.enable = false;

    graphics = {
      reduceMesa = false;
    };

    nvidia.prime = {
      offload = {
        enable = true;
        enableOffloadCmd = true;
      };
    };

    storage = {
      enable = true;
      root = {
        enableLuks = true;
        facter.serial = "50026B7686F8E2BA";
        ephemeral = {
          enable = true;
          type = "tmpfs";
          tmpfsSize = 16;
        };
      };
    };

    display = {
      virtual = {
        enable = false;
        resolution = "2048x2732";
        refreshRate = 120;
        edidBinary = ./ipad-pro-edid.bin;
        connector = "HDMI-A-2";
      };
    };
  };

  boot = rec {
    kernelPackages = pkgs.linuxKernel.packages.linux_zen;
    kernelModules = [ "v4l2loopback" ];
    extraModulePackages = [
      kernelPackages.v4l2loopback
      kernelPackages.universal-pidff
    ];
    kernelParams = [
      "microcode.amd_sha_check=off"
    ];

    loader = {
      efi.canTouchEfiVariables = true;

      grub = {
        memtest86.enable = true;
      };
    };
  };
}
