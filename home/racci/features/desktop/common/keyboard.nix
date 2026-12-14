{
  pkgs,
  ...
}:
let
  inherit (pkgs) keypunch vial wootility;
in
{
  apps.onDemand.apps = [
    keypunch
    vial
    wootility
  ];
}
