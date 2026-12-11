_:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkIf
    mkMerge
    ;

  cfg = config.server.monitoring;
  alertCfg = cfg.collector.alerting;

  alertRules = pkgs.writeText "prometheus-alert-rules.yml" (
    builtins.toJSON {
      groups = [
        {
          name = "node-alerts";
          rules = [
            {
              alert = "HostDown";
              expr = "up{job=\"node\"} == 0";
              "for" = "2m";
              labels.severity = "critical";
              annotations = {
                summary = "Host {{ $labels.instance }} is down";
                description = "{{ $labels.instance }} has been unreachable for more than 2 minutes.";
              };
            }
            {
              alert = "DiskSpaceCritical";
              expr = "(100 - (pve_disk_usage_bytes{id=~\"lxc/.+\"} / pve_disk_size_bytes{id=~\"lxc/.+\"} * 100)) * on(id) group_left(name) pve_guest_info < 10";
              "for" = "5m";
              labels.severity = "critical";
              annotations = {
                summary = "Disk space critical on {{ $labels.name }}";
                description = "Root filesystem on {{ $labels.name }} has less than 10% space remaining.";
              };
            }
            {
              alert = "HighCPUUsage";
              expr = "(pve_cpu_usage_ratio{id=~\"lxc/.+\"} * 100) * on(id) group_left(name) pve_guest_info > 90";
              "for" = "5m";
              labels.severity = "warning";
              annotations = {
                summary = "High CPU usage on {{ $labels.name }}";
                description = "CPU usage on {{ $labels.name }} has exceeded 90% for more than 5 minutes.";
              };
            }
            {
              alert = "HighMemoryUsage";
              expr = "(pve_memory_usage_bytes{id=~\"lxc/.+\"} / pve_memory_size_bytes{id=~\"lxc/.+\"} * 100) * on(id) group_left(name) pve_guest_info > 90";
              "for" = "5m";
              labels.severity = "warning";
              annotations = {
                summary = "High memory usage on {{ $labels.name }}";
                description = "Memory usage on {{ $labels.name }} has exceeded 90% for more than 5 minutes.";
              };
            }
            {
              alert = "ServiceDown";
              expr = "up{job!=\"node\"} == 0";
              "for" = "2m";
              labels.severity = "critical";
              annotations = {
                summary = "Service {{ $labels.job }} on {{ $labels.instance }} is down";
                description = "{{ $labels.job }} on {{ $labels.instance }} has been unreachable for more than 2 minutes.";
              };
            }
          ];
        }
      ];
    }
  );
in
{
  config = mkIf (cfg.enable && cfg.collector.enable && alertCfg.enable) (mkMerge [
    {
      services.prometheus = {
        alertmanagers = [
          {
            static_configs = [
              { targets = [ "localhost:9093" ]; }
            ];
          }
        ];

        ruleFiles = [ alertRules ];
      };

      services.prometheus.alertmanager = {
        enable = true;
        port = 9093;
        listenAddress = "[::]";

        configuration = {
          global = {
            resolve_timeout = "5m";
          };

          route = {
            receiver = "default";
            group_by = [
              "alertname"
              "instance"
            ];
            group_wait = "30s";
            group_interval = "5m";
            repeat_interval = "4h";

            routes =
              (lib.optional alertCfg.homeAssistant.enable {
                receiver = "home-assistant";
                matchers = [ ''severity=~"critical|warning"'' ];
                continue = true;
              })
              ++ (lib.optional alertCfg.nextcloudTalk.enable {
                receiver = "nextcloud-talk";
                matchers = [ ''severity="critical"'' ];
                continue = false;
              });
          };

          receivers = [
            { name = "default"; }
          ]
          ++ (lib.optional alertCfg.homeAssistant.enable {
            name = "home-assistant";
            webhook_configs = [
              {
                url_file = config.sops.secrets."MONITORING/HOME_ASSISTANT/WEBHOOK_URL".path;
                send_resolved = true;
              }
            ];
          })
          ++ (lib.optional alertCfg.nextcloudTalk.enable {
            name = "nextcloud-talk";
            webhook_configs = [
              {
                url_file = config.sops.secrets."MONITORING/NEXTCLOUD_TALK/WEBHOOK_URL".path;
                send_resolved = true;
              }
            ];
          });
        };
      };
    }

    (mkIf alertCfg.homeAssistant.enable {
      sops.secrets."MONITORING/HOME_ASSISTANT/WEBHOOK_URL" = { };
    })

    (mkIf alertCfg.nextcloudTalk.enable {
      sops.secrets."MONITORING/NEXTCLOUD_TALK/WEBHOOK_URL" = { };
    })
  ]);
}
