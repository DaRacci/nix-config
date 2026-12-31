{
  config,
  ...
}:
{
  sops.secrets = { };

  server = {
    dashboard = {
      icon = "mdi-monitor-dashboard";
      items.uptime = {
        title = "Uptime Kuma";
        icon = "sh-uptime-kuma";
      };
      items.grafana = {
        title = "Grafana";
        icon = "sh-grafana";
      };
    };

    proxy.virtualHosts = {
      uptime.extraConfig = ''
        reverse_proxy http://localhost:3001
      '';
    };

    monitoring = {
      collector.probes = {
        # Racci's desktop (Stash GraphQL on 9999, FreeCAD MCP on 9875).
        # Physical machine outside the cluster, so probe it over TCP instead of scraping.
        racci-desktop-stash = {
          target = "192.168.2.133:9999";
        };
        racci-desktop-ssh = {
          target = "192.168.2.133:22";
        };
      };
    };
  };

  services = {
    uptime-kuma = {
      enable = true;
      appriseSupport = true;
      settings = {
        HOST = "::";
      };
    };
  };

  server.network.openPortsForSources.${config.server.ioPrimaryHost}.tcp = [ 3001 ];
}
