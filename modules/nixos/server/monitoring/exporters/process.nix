_:
{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkIf;

  cfg = config.server.monitoring;
in
{
  config = mkIf (cfg.enable && cfg.exporters.process.enable) {
    services.prometheus.exporters.process = {
      enable = true;
      port = cfg.exporters.process.port;
      listenAddress = "[::]";
      # Per-thread metrics multiply every series by the thread count
      extraFlags = [ "--threads=false" ];
      settings.process_names = [
        # Remove nix store path from process name.
        {
          name = "{{.Matches.Wrapped}}";
          cmdline = [ "^/nix/store[^ ]*/(?P<Wrapped>[^ /]*)" ];
        }

      ];
    };

    server.network.openPortsForSources.${config.server.monitoringPrimaryHost}.tcp = [
      config.services.prometheus.exporters.process.port
    ];
  };
}
