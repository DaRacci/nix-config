{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib) mkIf mkEnableOption;
  inherit (pkgs) meshlab kicad;

  cfg = config.purpose.diy;
in
{
  options.purpose.diy.cad = {
    enable = mkEnableOption "CAD Software";
  };

  config = mkIf cfg.cad.enable {
    assertions = [
      {
        assertion = cfg.enable;
        message = "You must set `purpose.diy.enable` to true in order to use this module";
      }
    ];

    home.packages = [ cfg.cad.freecad.package ];

    apps.onDemand.apps = [
      meshlab
      kicad
    ];

    user.files.persistence.directories = [
      ".config/VCG"
      ".config/kicad"
      ".config/FreeCAD"
      ".local/share/FreeCAD"
    ];
  };
}
