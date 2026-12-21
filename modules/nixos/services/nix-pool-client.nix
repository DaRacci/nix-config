{
  config,
  lib,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkForce
    ;

  cfg = config.services.nixPoolClient;
in
{
  options.services.nixPoolClient = {
    enable = mkEnableOption "Nix client for the shared Incus pool store";
  };

  config = mkIf cfg.enable {
    boot.isContainer = true;

    nix.settings.store = "daemon";
    environment.variables.NIX_REMOTE = "daemon";

    nix.gc.automatic = mkForce false;
    services.angrr.enable = mkForce false;

    systemd.services.nix-daemon.enable = mkForce false;
    systemd.sockets.nix-daemon.enable = mkForce false;
    systemd.services.attic-watch-store.enable = mkForce false;
  };
}
