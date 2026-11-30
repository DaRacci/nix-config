{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.purpose.diy;
in
{
  options.purpose.diy.cad = {
    enable = lib.mkEnableOption "CAD Software";
  };

  config = lib.mkIf cfg.cad.enable {
    assertions = [
      {
        assertion = cfg.enable;
        message = "You must set `purpose.diy.enable` to true in order to use this module";
      }
    ];

    home.packages = [
      cfg.cad.freecad.package
      pkgs.meshlab
      pkgs.kicad
    ];

    user.files.persistence.directories = [
      ".config/VCG"
      ".config/kicad"
      ".config/FreeCAD"
      ".local/share/FreeCAD"
    ];
  };
}
