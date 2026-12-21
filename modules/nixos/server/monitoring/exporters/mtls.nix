_:
{
  self,
  config,
  lib,
  ...
}:
let
  inherit (builtins)
    listToAttrs
    ;

  inherit (lib)
    literalExpression
    mkEnableOption
    mkIf
    mkMerge
    nameValuePair
    ;

  cfg = config.server.monitoring;
  hostSecretFile = file: "${self}/hosts/server/${config.host.name}/secrets/metrics-tls/${file}";
  webConfigPath = "/etc/metrics-tls/exporter-web-config.yml";

  mkMetricsSecret =
    {
      entry,
      owner ? "root",
      group ? "metrics-tls",
      mode ? "0440",
    }:
    nameValuePair "metrics-tls/${entry}" {
      format = "binary";
      sopsFile = hostSecretFile entry;
      inherit owner group mode;
    };

  mkPrometheusSecret =
    {
      entry,
      owner ? "prometheus",
      group ? "prometheus",
      mode ? "0400",
    }:
    nameValuePair "metrics-tls/${entry}" {
      format = "binary";
      sopsFile = hostSecretFile entry;
      inherit owner group mode;
    };
in
{
  options.server.monitoring.mtls.enable =
    mkEnableOption "mTLS for metrics exporters and scrape targets"
    // {
      default = cfg.enable;
      defaultText = literalExpression "cfg.enable";
    };

  config = mkIf (cfg.enable && cfg.mtls.enable) (mkMerge [
    {
      users.groups.metrics-tls = { };

      sops.secrets = listToAttrs [
        (mkMetricsSecret { entry = "SERVER_CERT"; })
        (mkMetricsSecret { entry = "SERVER_KEY"; })
        (mkMetricsSecret {
          entry = "CA_CERT";
          group = "root";
          mode = "0444";
        })
      ];

      environment.etc."metrics-tls/exporter-web-config.yml" = {
        mode = "0444";
        text = ''
          tls_server_config:
            cert_file: ${config.sops.secrets."metrics-tls/SERVER_CERT".path}
            key_file: ${config.sops.secrets."metrics-tls/SERVER_KEY".path}
            client_auth_type: RequireAndVerifyClientCert
            client_auth_ca_file: ${config.sops.secrets."metrics-tls/CA_CERT".path}
        '';
      };
    }

    (mkIf (config.host.name == config.server.monitoringPrimaryHost) {
      sops.secrets = listToAttrs [
        (mkPrometheusSecret { entry = "CLIENT_CERT"; })
        (mkPrometheusSecret { entry = "CLIENT_KEY"; })
      ];
    })

    (mkIf cfg.exporters.node.enable {
      services.prometheus.exporters.node.extraFlags = [ "--web.config.file=${webConfigPath}" ];
      systemd.services.prometheus-node-exporter.serviceConfig.SupplementaryGroups = [ "metrics-tls" ];
    })

    (mkIf cfg.exporters.process.enable {
      services.prometheus.exporters.process.extraFlags = [ "--web.config.file=${webConfigPath}" ];
      systemd.services.prometheus-process-exporter.serviceConfig.SupplementaryGroups = [ "metrics-tls" ];
    })

    (mkIf cfg.exporters.postgres.enable {
      services.prometheus.exporters.postgres.extraFlags = [ "--web.config.file=${webConfigPath}" ];
      systemd.services.prometheus-postgres-exporter.serviceConfig.SupplementaryGroups = [ "metrics-tls" ];
    })

    (mkIf cfg.exporters.redis.enable {
      users.users.redis-exporter = {
        isSystemUser = true;
        group = "redis-exporter";
      };
      users.groups.redis-exporter = { };

      services.prometheus.exporters.redis.extraFlags = [
        "-tls-server-cert-file=${config.sops.secrets."metrics-tls/SERVER_CERT".path}"
        "-tls-server-key-file=${config.sops.secrets."metrics-tls/SERVER_KEY".path}"
        "-tls-server-ca-cert-file=${config.sops.secrets."metrics-tls/CA_CERT".path}"
      ];
      systemd.services.prometheus-redis-exporter.serviceConfig = {
        DynamicUser = false;
        SupplementaryGroups = [ "metrics-tls" ];
      };
    })

    (mkIf cfg.exporters.caddy.enable {
      systemd.services.caddy.serviceConfig.SupplementaryGroups = [ "metrics-tls" ];
    })
  ]);
}
