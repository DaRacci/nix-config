_:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkIf;

  cfg = config.server.monitoring;

  blackboxConfig = pkgs.writeText "blackbox-exporter.yml" ''
    modules:
      tcp_connect:
        prober: tcp
        timeout: 5s
      icmp:
        prober: icmp
        timeout: 5s
  '';
in
{
  config = mkIf (cfg.enable && cfg.exporters.blackbox.enable) {
    services.prometheus.exporters.blackbox = {
      enable = true;
      port = cfg.exporters.blackbox.port;
      listenAddress = "[::]";
      configFile = blackboxConfig;
    };

    server.network.openPortsForSources.${config.server.monitoringPrimaryHost}.tcp = [
      config.services.prometheus.exporters.blackbox.port
    ];
  };
}
