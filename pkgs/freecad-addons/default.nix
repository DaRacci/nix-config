{
  pkgs,
}:
let
  inherit (pkgs) python3Packages;
in
{
  fasteners = pkgs.callPackage ./fasteners.nix { };

  freecad-mcp = python3Packages.callPackage ./freecad-mcp.nix { };
}
