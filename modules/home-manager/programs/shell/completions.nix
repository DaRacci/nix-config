{
  osConfig ? null,
  pkgs,
  ...
}:
{
  config = {
    programs.carapace = {
      enable = osConfig == null || osConfig.host.device.role != "server";
      package = pkgs.carapace;
    };
  };
}
