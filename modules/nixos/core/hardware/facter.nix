{
  hostDirectory ? null,
  lib,
  ...
}:
let
  inherit (lib) mkIf mkDefault;

  reportPath = if hostDirectory == null then null else "${hostDirectory}/facter.json";
in
{
  config = mkIf (reportPath != null && builtins.pathExists reportPath) {
    hardware.facter = {
      reportPath = mkDefault reportPath;
      enable = mkDefault false;
    };
  };
}
