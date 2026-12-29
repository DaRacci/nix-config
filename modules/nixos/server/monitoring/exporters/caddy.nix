_:
{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkIf mkMerge;

  cfg = config.server.monitoring;
in
{
  config = mkMerge [
    (mkIf (cfg.enable && cfg.exporters.caddy.enable) {
      services.caddy = {
        globalConfig = lib.mkAfter ''
          metrics {
            per_host
          }
        '';

        virtualHosts =
          if cfg.mtls.enable then
            {
              "https://:${toString cfg.exporters.caddy.port}".extraConfig = ''
                tls ${config.sops.secrets."metrics-tls/SERVER_CERT".path} ${
                  config.sops.secrets."metrics-tls/SERVER_KEY".path
                } {
                  client_auth {
                    mode require_and_verify
                    trust_pool file ${config.sops.secrets."metrics-tls/CA_CERT".path}
                  }
                }

                metrics
              '';
            }
          else
            {
              ":${toString cfg.exporters.caddy.port}".extraConfig = ''
                metrics
              '';
            };
      };

      server.network.openPortsForSources.${config.server.monitoringPrimaryHost}.tcp = [
        cfg.exporters.caddy.port
      ];
    })

    (mkIf (cfg.enable && cfg.exporters.caddy.enable && cfg.logs.enable) {
      systemd.services.alloy.serviceConfig.SupplementaryGroups = [ "caddy" ]; # Allow alloy to read caddy logs

      server.monitoring.logs.extraConfiguration = ''
        loki.source.file "caddy_access" {
          file_match {
            enabled = true
          }

          targets = [
            {
              __path__ = "/var/log/caddy/*.log",
              __path_exclude__ = "/var/log/caddy/*.gz",
              job = "caddy_access",
            },
          ]

          forward_to = [loki.process.caddy.receiver]
        }

        loki.process "caddy" {
          forward_to = [loki.write.default.receiver]

          stage.json {
            expressions = {
              level = "level",
              ts = "ts",
              msg = "msg",
              logger = "logger",
              bytes_read = "bytes_read",
              duration = "duration",
              size = "size",
              status = "status",
              ip = "request.remote_addr",

              request = "request",
              resp_headers = "resp_headers",
            }
          }

          stage.labels {
            values = {
              detected_level = "detected_level",
              logger = "logger",
              status = "status",
            }
          }

          stage.timestamp {
            source = "ts"
            format = "Unix"
          }
        }
      '';
    })
  ];
}
