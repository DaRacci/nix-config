{
  isThisIOPrimaryHost,
  isThisMonitoringPrimaryHost,
  collectAllAttrs,
  ...
}:
{
  config,
  lib,
  ...
}:
let
  inherit (builtins)
    length
    attrNames
    ;
  inherit (lib)
    literalExpression
    mkEnableOption
    mkOption
    ;
  inherit (lib.types)
    attrsOf
    bool
    int
    nullOr
    path
    port
    str
    submodule
    enum
    ;

  cfg = config.server.monitoring;

  hasPostgresDatabases = (collectAllAttrs "server.database.postgres" |> attrNames |> length) > 0;
  hasRedisInstances = (collectAllAttrs "server.database.redis" |> attrNames |> length) > 0;

  mkExporterOption =
    {
      name,

      enableDescription,
      enableDefault ? cfg.enable,
      enableDefaultText ? literalExpression "cfg.enable",

      exporterPort,
      supportsMtls ? true,
    }:
    {
      enable = mkEnableOption enableDescription // {
        default = enableDefault;
        defaultText = enableDefaultText;
      };

      port = mkOption {
        type = port;
        default = exporterPort;
        description = "Port the ${name} exporter listens on.";
      };

      supportsMtls = mkOption {
        type = bool;
        default = supportsMtls;
        description = "Whether to enable mTLS transport for the ${name} exporter.";
      };
    };
in
{
  options.server.monitoring = {
    enable = mkEnableOption "monitoring for this server" // {
      default = true;
    };

    retention = {
      metrics = mkOption {
        type = str;
        default = "90d";
        description = "Prometheus TSDB retention period.";
      };

      logs = mkOption {
        type = str;
        default = "90d";
        description = "Loki log retention period.";
      };
    };

    exporters = {
      node =
        mkExporterOption {
          name = "node";
          enableDescription = "node_exporter for system-level metrics";
          exporterPort = 9100;
        }
        // {
          textfileDir = mkOption {
            type = str;
            default = "/var/lib/prometheus-node-exporter/textfile";
            description = ''
              Root-owned directory read by the node_exporter textfile collector and written by local metric scripts.
            '';
          };
        };

      process = mkExporterOption {
        name = "process";
        enableDescription = "Process exporter for monitoring specific process";
        exporterPort = 9256;
      };

      caddy = mkExporterOption {
        name = "caddy";
        enableDescription = "Caddy metrics exporter";
        enableDefault = cfg.enable && config.services.caddy.enable;
        enableDefaultText = literalExpression "cfg.enable && config.services.caddy.enable";
        exporterPort = 3019;
      };

      postgres = mkExporterOption {
        name = "postgres";
        enableDescription = "PostgreSQL exporter";
        enableDefault = cfg.enable && isThisIOPrimaryHost && hasPostgresDatabases;
        enableDefaultText = literalExpression "cfg.enable && thisIsIOPrimaryHost && hasPostgresDatabases";
        exporterPort = 9187;
      };

      redis = mkExporterOption {
        name = "redis";

        enableDescription = "Redis exporter";
        enableDefault = cfg.enable && isThisIOPrimaryHost && hasRedisInstances;
        enableDefaultText = literalExpression "cfg.enable && thisIsIOPrimaryHost && hasRedisInstances";
        exporterPort = 9121;
      };

      fail2ban = mkExporterOption {
        name = "fail2ban";
        enableDescription = "fail2ban metrics exporter";
        enableDefault = cfg.enable && isThisIOPrimaryHost && config.server.fail2ban.enable or false;
        enableDefaultText = literalExpression "cfg.enable && isThisIOPrimaryHost && config.server.fail2ban.enable";
        exporterPort = 9191;
        supportsMtls = false;
      };

      blackbox = mkExporterOption {
        name = "blackbox";
        enableDescription = "blackbox exporter for probing external endpoints";
        enableDefault = cfg.enable && isThisMonitoringPrimaryHost;
        enableDefaultText = literalExpression "cfg.enable && isThisMonitoringPrimaryHost";
        exporterPort = 9115;
        supportsMtls = false;
      };
    };

    scrapeConfigs = mkOption {
      default = { };
      type = attrsOf (
        submodule (
          { name, ... }:
          {
            options = {
              job_name = mkOption {
                type = str;
                default = name;
                description = "Prometheus job name for this scrape target.";
              };

              host = mkOption {
                type = str;
                default = config.host.name;
                defaultText = literalExpression "config.host.name";
                description = "Host to scrape metrics from.";
              };

              port = mkOption {
                type = int;
                description = "Port the metrics endpoint listens on.";
              };

              metrics_path = mkOption {
                type = str;
                default = "/metrics";
                description = "HTTP path to the metrics endpoint.";
              };

              scheme = mkOption {
                type = enum [
                  "http"
                  "https"
                ];
                default = "http";
                description = "URL scheme for scraping.";
              };

              mtls = mkOption {
                type = bool;
                default = true;
                description = ''
                  Apply the fleet mTLS client certificate and pinned Metrics Intermediate CA to this scrape target.
                  Disable only for targets that do not support mTLS yet.
                '';
              };

              bearer_token_secret = mkOption {
                type = nullOr str;
                default = null;
                description = ''
                  SOPS secret path for bearer token authentication.
                  When set, the secret will be created on the monitoring primary host.
                '';
              };

              tls_skip_verify = mkOption {
                type = bool;
                default = false;
                description = ''
                  Skip TLS certificate verification for this target.
                  Required for endpoints serving a self-signed certificate, such as the Incus metrics API.
                '';
              };

              tls_client_cert_secret = mkOption {
                type = nullOr str;
                default = null;
                description = ''
                  SOPS secret path for the TLS client certificate used to authenticate to this target.
                  When set, the secret will be created on the monitoring primary host.
                '';
              };

              tls_client_key_secret = mkOption {
                type = nullOr str;
                default = null;
                description = ''
                  SOPS secret path for the TLS client key used to authenticate to this target.
                  When set, the secret will be created on the monitoring primary host.
                '';
              };

              tls_client_cert_sops_file = mkOption {
                type = nullOr path;
                default = null;
                description = ''
                  Binary SOPS file holding the TLS client certificate chain for this target.
                  When set, the secret declared by tls_client_cert_secret is created from this file.
                '';
              };

              tls_client_key_sops_file = mkOption {
                type = nullOr path;
                default = null;
                description = ''
                  Binary SOPS file holding the TLS client key for this target.
                  When set, the secret declared by tls_client_key_secret is created from this file.
                '';
              };

              tls_ca_file = mkOption {
                type = nullOr path;
                default = null;
                description = ''
                  Public CA certificate bundle used to verify the target's server certificate.
                '';
              };

              tls_server_name = mkOption {
                type = nullOr str;
                default = null;
                description = ''
                  Server name to verify against the target certificate's SANs.
                '';
              };
            };
          }
        )
      );
      description = ''
        Declarative scrape configs for services running on this host.
        These are collected by the monitoring primary host and converted
        into Prometheus scrape configurations.
      '';
    };

    logs = {
      enable = mkEnableOption "Alloy log shipping" // {
        default = cfg.enable;
        defaultText = literalExpression "cfg.enable";
      };
    };

    collector = {
      enable = mkEnableOption "monitoring collector services (Prometheus, Loki, Grafana)" // {
        default = isThisMonitoringPrimaryHost && cfg.enable;
        defaultText = literalExpression "thisIsMonitoringPrimaryHost && cfg.enable";
      };

      grafana = {
        kanidm = {
          enable = mkEnableOption "Kanidm OAuth2 authentication for Grafana" // {
            default = true;
          };
        };
      };

      otlp = {
        enable = mkEnableOption "OTLP/HTTP ingestion via Grafana Alloy" // {
          default = isThisMonitoringPrimaryHost && cfg.enable;
          defaultText = literalExpression "isThisMonitoringPrimaryHost && cfg.enable";
        };

        port = mkOption {
          type = int;
          default = 4318;
          description = "Port for the OTLP/HTTP ingestion endpoint.";
        };

        bearerTokenSecret = mkOption {
          type = str;
          default = "MONITORING/OLTP/BEARER_TOKEN";
          description = "SOPS secret path used as the bearer token for OTLP/HTTP ingestion.";
        };

        subdomain = mkOption {
          type = str;
          default = "otlp";
          description = "Subdomain used for the OTLP/HTTP ingestion endpoint.";
        };
      };

      probes = mkOption {
        default = { };
        type = attrsOf (
          submodule (
            { name, ... }:
            {
              options = {
                job_name = mkOption {
                  type = str;
                  default = "probe-${name}";
                  description = "Prometheus job name for this probe.";
                };

                target = mkOption {
                  type = str;
                  description = ''
                    Endpoint to probe: `host:port` for `tcp_connect`, bare host for `icmp`.
                  '';
                };

                module = mkOption {
                  type = enum [
                    "tcp_connect"
                    "icmp"
                  ];
                  default = "tcp_connect";
                  description = "blackbox_exporter module used to run this probe.";
                };
              };
            }
          )
        );
        description = ''
          External endpoints probed by the blackbox exporter on this host.
          Each entry becomes a `/probe` scrape job, so `probe_success` is available
          for endpoints that cannot run an exporter of their own.
        '';
      };

      alerting = {
        enable = mkEnableOption "Alertmanager and alert rules" // {
          default = cfg.enable;
          defaultText = literalExpression "cfg.enable";
        };

        homeAssistant = {
          enable = mkEnableOption "Home Assistant webhook alerting" // {
            default = false;
          };
        };

        nextcloudTalk = {
          enable = mkEnableOption "Nextcloud Talk webhook alerting" // {
            default = false;
          };
        };
      };

      proxmox = {
        enable = mkEnableOption "Proxmox VE metrics collection" // {
          default = isThisMonitoringPrimaryHost && cfg.enable;
          defaultText = literalExpression "isThisMonitoringPrimaryHost && cfg.enable";
        };
      };
    };
  };
}
