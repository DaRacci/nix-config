{
  hmUserAttrs,
  ...
}:
{
  config,
  lib,
  ...
}:
let
  inherit (lib)
    concatMap
    literalExpression
    mkEnableOption
    mkIf
    optional
    unique
    ;

  cfg = config.core.hm-helper.freecad;

  freecadPorts = unique (
    concatMap (
      user:
      let
        freecad = user.purpose.diy.cad.freecad or null;
      in
      optional (
        freecad != null
        && (freecad.mcp.enable or false)
        && (freecad.mcp.remote.enable or false)
        && (freecad.mcp.remote.openFirewall or false)
      ) freecad.mcp.port
    ) hmUserAttrs
  );
in
{
  options.core.hm-helper.freecad = {
    enable =
      (mkEnableOption "FreeCAD MCP firewall rules when a Home-Manager user enables remote access.")
      // {
        default = freecadPorts != [ ];
        defaultText = literalExpression "any Home-Manager user has FreeCAD MCP remote access enabled";
      };
  };

  config = mkIf (cfg.enable && freecadPorts != [ ]) {
    networking.firewall.allowedTCPPorts = freecadPorts;
  };
}
