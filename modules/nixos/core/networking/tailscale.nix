{
  self,
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    getExe'
    optional
    mkIf
    mkEnableOption
    ;
  cfg = config.core.networking.tailscale;
in
{
  options.core.networking.tailscale.enable = mkEnableOption "tailscale configuration";

  config = mkIf cfg.enable {
    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedUDPPorts = [
      config.services.tailscale.port
    ];

    sops.secrets.TAILSCALE_AUTH_KEY = {
      sopsFile = "${self}/hosts/secrets.yaml";
      restartUnits = [
        "tailscaled-autoconnect.service"
        "tailscaled.service"
      ];
    };

    services.tailscale = {
      enable = true;
      disableUpstreamLogging = true;
      disableTaildrop = true;
      useRoutingFeatures = "client";

      authKeyFile = config.sops.secrets.TAILSCALE_AUTH_KEY.path;

      extraUpFlags = [
        "--accept-dns=true"
        "--accept-routes=true"
      ];

      tags = [
        "nixos"
      ]
      ++ config.host.device.purpose
      ++ (optional (config.host.device.role != null) config.host.device.role)
      ++ (optional config.host.device.isVirtual "virtual")
      ++ (optional config.host.device.isHeadless "headless");
    };

    systemd = {
      services.tailscaled.environment.TS_DEBUG_FIREWALL_MODE = "nftables";

      services.tailscale-check = {
        description = "Check Tailscale login status";
        after = [ "tailscaled.service" ];
        wants = [ "tailscaled.service" ];
        serviceConfig = {
          Type = "oneshot";
          User = "root";
          ExecStart = "${getExe' pkgs.systemd "systemctl"} start tailscaled-autoconnect.service";
        };
      };

      timers.tailscale-check = {
        description = "Periodically check Tailscale login status";
        wantedBy = [ "timers.target" ];
        after = [ "tailscaled.service" ];
        requires = [ "tailscaled.service" ];
        timerConfig = {
          OnStartupSec = "30s";
          OnUnitActiveSec = "20m";
          Persistent = true;
        };
      };
    };

    host.persistence.directories = [
      {
        directory = "/var/lib/tailscale";
        backup = "critical";
      }
    ];
  };
}
