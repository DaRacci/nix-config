{
  lib,
  callPackage,
}:
callPackage ./mkFreeCadAddon.nix { } {
  pname = "freecad-fasteners";
  version = "0.6.00";
  owner = "shaise";
  repo = "FreeCAD_FastenersWB";
  rev = "375a73d9706a30072c132fb061e7636e8ed99f82";
  hash = "sha256-1/ui71+AW+GhkqdMPxzAKndAufXVba6u6c84mr4x6GM=";
  target = "Fasteners";

  meta = {
    description = "Fasteners workbench for FreeCAD";
    homepage = "https://github.com/shaise/FreeCAD_FastenersWB";
    license = lib.licenses.lgpl2Plus;
  };
}
