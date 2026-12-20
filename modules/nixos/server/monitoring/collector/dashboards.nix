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

  # Dashboard JSON files will be placed in the Nix store and provisioned by Grafana
  dashboardsDir = pkgs.runCommand "grafana-dashboards" { } ''
    mkdir -p $out
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        name: dashboard: "cp ${pkgs.writeText "${name}.json" (builtins.toJSON dashboard)} $out/${name}.json"
      ) dashboards
    )}
  '';

  dashboards = {
    cluster-overview = {
      annotations.list = [ ];
      editable = true;
      fiscalYearStartMonth = 0;
      graphTooltip = 1;
      links = [ ];
      panels = [
        {
          title = "Hosts Up";
          type = "stat";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "count(up{job=\"node\"} == 1)";
              legendFormat = "Up";
            }
          ];
          gridPos = {
            x = 0;
            y = 0;
            w = 4;
            h = 4;
          };
        }
        {
          title = "Hosts Down";
          type = "stat";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "count(up{job=\"node\"} == 0) or vector(0)";
              legendFormat = "Down";
            }
          ];
          gridPos = {
            x = 4;
            y = 0;
            w = 4;
            h = 4;
          };
        }
        {
          title = "Active Alerts";
          type = "stat";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "count(ALERTS{alertstate=\"firing\"}) or vector(0)";
              legendFormat = "Firing";
            }
          ];
          gridPos = {
            x = 8;
            y = 0;
            w = 4;
            h = 4;
          };
        }
        {
          title = "CPU Usage per Host";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "(pve_cpu_usage_ratio{id=~\"lxc/.+\"} * 100) * on(id) group_left(name) pve_guest_info";
              legendFormat = "{{ name }}";
            }
          ];
          gridPos = {
            x = 0;
            y = 4;
            w = 12;
            h = 8;
          };
        }
        {
          title = "Memory Usage per Host";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "(pve_memory_usage_bytes{id=~\"lxc/.+\"} / pve_memory_size_bytes{id=~\"lxc/.+\"} * 100) * on(id) group_left(name) pve_guest_info";
              legendFormat = "{{ name }}";
            }
          ];
          gridPos = {
            x = 12;
            y = 4;
            w = 12;
            h = 8;
          };
        }
        {
          title = "Disk Usage per Host";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "(pve_disk_usage_bytes{id=~\"lxc/.+\"} / pve_disk_size_bytes{id=~\"lxc/.+\"} * 100) * on(id) group_left(name) pve_guest_info";
              legendFormat = "{{ name }}";
            }
          ];
          gridPos = {
            x = 0;
            y = 12;
            w = 12;
            h = 8;
          };
        }
        {
          title = "Network Traffic per Host";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "rate(pve_network_receive_bytes_total{id=~\"lxc/.+\"}[5m]) * 8 * on(id) group_left(name) pve_guest_info";
              legendFormat = "{{ name }} rx";
            }
            {
              expr = "rate(pve_network_transmit_bytes_total{id=~\"lxc/.+\"}[5m]) * 8 * on(id) group_left(name) pve_guest_info";
              legendFormat = "{{ name }} tx";
            }
          ];
          gridPos = {
            x = 12;
            y = 12;
            w = 12;
            h = 8;
          };
        }
      ];
      schemaVersion = 39;
      tags = [
        "cluster"
        "overview"
      ];
      templating.list = [ ];
      time = {
        from = "now-6h";
        to = "now";
      };
      title = "Cluster Overview";
      uid = "cluster-overview";
    };

    incus = {
      annotations.list = [ ];
      editable = true;
      graphTooltip = 1;
      links = [ ];
      panels = [
        {
          title = "Instances";
          type = "stat";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "count(incus_boot_time_seconds)";
              legendFormat = "Running";
            }
          ];
          gridPos = {
            x = 0;
            y = 0;
            w = 6;
            h = 4;
          };
        }
        {
          title = "Storage Pool Usage";
          type = "stat";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "100 * sum(incus_storage_pool_used_bytes) / sum(incus_storage_pool_size_bytes)";
              legendFormat = "Used";
            }
          ];
          fieldConfig.defaults.unit = "percent";
          gridPos = {
            x = 6;
            y = 0;
            w = 6;
            h = 4;
          };
        }
        {
          title = "CPU Usage per Instance";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "sum by (name, project) (rate(incus_cpu_seconds_total{mode!=\"idle\"}[5m]))";
              legendFormat = "{{ project }}/{{ name }}";
            }
          ];
          fieldConfig.defaults.unit = "percentunit";
          gridPos = {
            x = 12;
            y = 0;
            w = 12;
            h = 8;
          };
        }
        {
          title = "Memory Usage per Instance";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "sum by (name, project) (incus_memory_Active_bytes)";
              legendFormat = "{{ project }}/{{ name }}";
            }
          ];
          fieldConfig.defaults.unit = "bytes";
          gridPos = {
            x = 0;
            y = 4;
            w = 12;
            h = 8;
          };
        }
        {
          title = "Network Traffic per Instance";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "sum by (name, project) (rate(incus_network_receive_bytes_total[5m]))";
              legendFormat = "{{ project }}/{{ name }} rx";
            }
            {
              expr = "sum by (name, project) (rate(incus_network_transmit_bytes_total[5m]))";
              legendFormat = "{{ project }}/{{ name }} tx";
            }
          ];
          fieldConfig.defaults.unit = "Bps";
          gridPos = {
            x = 12;
            y = 8;
            w = 12;
            h = 8;
          };
        }
        {
          title = "Disk I/O per Instance";
          type = "timeseries";
          datasource = {
            type = "prometheus";
            uid = "prometheus";
          };
          targets = [
            {
              expr = "sum by (name, project) (rate(incus_disk_read_bytes_total[5m]))";
              legendFormat = "{{ project }}/{{ name }} read";
            }
            {
              expr = "sum by (name, project) (rate(incus_disk_written_bytes_total[5m]))";
              legendFormat = "{{ project }}/{{ name }} write";
            }
          ];
          fieldConfig.defaults.unit = "Bps";
          gridPos = {
            x = 0;
            y = 12;
            w = 12;
            h = 8;
          };
        }
        {
          title = "Incus Logs";
          type = "logs";
          datasource = {
            type = "loki";
            uid = "loki";
          };
          targets = [
            {
              expr = "{instance=\"incus\"}";
            }
          ];
          gridPos = {
            x = 12;
            y = 12;
            w = 12;
            h = 8;
          };
        }
      ];
      schemaVersion = 39;
      tags = [
        "incus"
        "virtualisation"
      ];
      templating.list = [ ];
      time = {
        from = "now-6h";
        to = "now";
      };
      title = "Incus";
      uid = "incus";
    };

    logs-explorer = {
      annotations.list = [ ];
      editable = true;
      panels = [
        {
          title = "Log Volume";
          type = "timeseries";
          datasource = {
            type = "loki";
            uid = "loki";
          };
          targets = [
            {
              expr = "sum(count_over_time({job=~\".+\"}[5m])) by (host)";
              legendFormat = "{{ host }}";
            }
          ];
          gridPos = {
            x = 0;
            y = 0;
            w = 24;
            h = 6;
          };
        }
        {
          title = "Logs";
          type = "logs";
          datasource = {
            type = "loki";
            uid = "loki";
          };
          targets = [
            {
              expr = "{job=~\".+\"}";
            }
          ];
          gridPos = {
            x = 0;
            y = 6;
            w = 24;
            h = 18;
          };
        }
      ];
      schemaVersion = 39;
      tags = [ "logs" ];
      templating.list = [ ];
      time = {
        from = "now-1h";
        to = "now";
      };
      title = "Logs Explorer";
      uid = "logs-explorer";
    };
  };
in
{
  config = mkIf (cfg.enable && cfg.collector.enable) {
    services.grafana.provision.dashboards.settings.providers = [
      {
        name = "default";
        orgId = 1;
        folder = "";
        type = "file";
        disableDeletion = false;
        editable = true;
        options.path = dashboardsDir;
      }
    ];
  };
}
