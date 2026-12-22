{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkDefault;
in
{

  imports = [
    ./storage
    ./backlight.nix
    ./biometrics.nix
    ./bluetooth.nix
    ./cooling.nix
    ./display.nix
    ./facter.nix
    ./openrgb.nix
    ./graphics.nix
    ./nvidia-booted-userspace.nix
  ];

  options = { };

  config = {
    hardware.enableRedistributableFirmware = mkDefault (!config.host.device.isVirtual);
  };
}
