{
  serverConfigurations,
  ...
}:
{
  config,
  lib,
  self,
  ...
}:
let
  inherit (lib)
    mkForce
    mkIf
    optional
    optionals
    concatMap
    concatStringsSep
    ;

  cfg = config.server.monitoring;
  otlpCfg = cfg.collector.otlp;
  clusterDomain = self.data.network.cluster.domain;
  clusterHost = c: "${c.host.name}.${clusterDomain}";
  sample_limit = 100000;

  # Go runtime and promhttp handler metrics are exporter debug noise on every target.
  dropSelfMetrics = [
    {
      source_labels = [ "__name__" ];
      regex = "go_.*|promhttp_.*";
      action = "drop";
    }
  ];

  # every login or build mints a uniquely named instance, so their state churns a fresh series each time.
  transientUnits = [
    "session-"
    "user@"
    "run-"
    "nix-daemon@"
    "systemd-coredump@"
  ];

  # Host kernel, root filesystem and device management run outside the LXC, so their state carries no signal.
  containerIrrelevantUnits = [
    "systemd-ask-password"
    "systemd-boot-random-seed"
    "systemd-fsck-root"
    "systemd-hibernate-clear"
    "systemd-hostnamed"
    "systemd-importd"
    "systemd-journal-catalog-update"
    "systemd-machine-id-commit"
    "systemd-machined"
    "systemd-modules-load"
    "systemd-pcrlogin"
    "systemd-pstore"
    "systemd-random-seed"
    "systemd-remount-fs"
    "systemd-soft-reboot"
    "systemd-tmpfiles-clean"
    "systemd-tpm2-setup"
    "systemd-udevd"
    "systemd-update-done"
    "systemd-update-utmp"
    "systemd-user-sessions"
    "systemd-vconsole-setup"
    "modprobe@"
    "getty@"
    "console-getty"
    "user@"
    "avahi-daemon"
  ];

  transientUnitsRegex = "node_systemd_unit_state;(${concatStringsSep "|" transientUnits}).*\\.(scope|service)";
  containerIrrelevantUnitsRegex = "(${concatStringsSep "|" containerIrrelevantUnits}).*\\.service";

  # Build scrape targets from all server configurations
  nodeTargets =
    serverConfigurations
    |> builtins.filter (c: c.server.monitoring.enable && c.server.monitoring.exporters.node.enable)
    |> map (c: "${clusterHost c}:9100");

  caddyTargets =
    serverConfigurations
    |> builtins.filter (c: c.server.monitoring.enable && c.server.monitoring.exporters.caddy.enable)
    |> map (c: "${clusterHost c}:3019");

  postgresTargets =
    serverConfigurations
    |> builtins.filter (c: c.server.monitoring.enable && c.server.monitoring.exporters.postgres.enable)
    |> map (c: "${clusterHost c}:9187");

  redisTargets =
    serverConfigurations
    |> builtins.filter (c: c.server.monitoring.enable && c.server.monitoring.exporters.redis.enable)
    |> map (c: "${clusterHost c}:9121");

  fail2banTargets =
    serverConfigurations
    |> builtins.filter (c: c.server.monitoring.enable && c.server.monitoring.exporters.fail2ban.enable)
    |> map (c: "${clusterHost c}:9191");

  processTargets =
    serverConfigurations
    |> builtins.filter (c: c.server.monitoring.enable && c.server.monitoring.exporters.process.enable)
    |> map (c: "${clusterHost c}:9256");

  # Collect declarative scrape configs from all servers (postgres pattern).
  # Each host declares server.monitoring.scrapeConfigs.<name> = { port = X; ... };
  # The collector aggregates them and creates sops.secrets for any bearer tokens.
  allScrapeConfigs =
    serverConfigurations
    |> builtins.filter (c: c.server.monitoring.enable && c.server.monitoring.scrapeConfigs != { });

  hostScrapeConfigs =
    allScrapeConfigs
    |> concatMap (
      c:
      builtins.attrValues c.server.monitoring.scrapeConfigs
      |> map (
        sc:
        {
          inherit (sc) job_name metrics_path scheme;
          inherit sample_limit;
          metric_relabel_configs = dropSelfMetrics;
          static_configs = [
            {
              targets = [ "${sc.host}:${toString sc.port}" ];
            }
          ];
        }
        // lib.optionalAttrs (sc.bearer_token_secret != null) {
          bearer_token_file = config.sops.secrets.${sc.bearer_token_secret}.path;
        }
      )
    );
in
{
  config = mkIf (cfg.enable && cfg.collector.enable) {
    users.users.prometheus.uid = mkForce 950;
    users.groups.prometheus.gid = mkForce 950;

    sops.secrets =
      allScrapeConfigs
      |> concatMap (
        c:
        builtins.attrValues c.server.monitoring.scrapeConfigs
        |> builtins.filter (sc: sc.bearer_token_secret != null)
        |> map (sc: {
          name = sc.bearer_token_secret;
          value = {
            owner = "prometheus";
            group = "prometheus";
          };
        })
      )
      |> builtins.listToAttrs;

    server.proxy.virtualHosts.prometheus =
      let
        inherit (config.services.prometheus) port;
      in
      {
        ports = [ port ];
        extraConfig = ''
          reverse_proxy http://localhost:${toString port}
        '';
      };

    services.prometheus = {
      enable = true;
      checkConfig = "syntax-only";
      port = 9090;
      listenAddress = "[::]";
      extraFlags = optionals otlpCfg.enable [ "--web.enable-remote-write-receiver" ];

      retentionTime = cfg.retention.metrics;

      globalConfig = {
        scrape_interval = "15s";
        evaluation_interval = "15s";
      };

      scrapeConfigs =
        (optional (nodeTargets != [ ]) {
          inherit sample_limit;
          job_name = "node";
          static_configs = [
            { targets = nodeTargets; }
          ];

          metric_relabel_configs = dropSelfMetrics ++ [
            {
              source_labels = [
                "__name__"
                "name"
              ];
              regex = transientUnitsRegex;
              action = "drop";
            }
            {
              source_labels = [ "name" ];
              regex = containerIrrelevantUnitsRegex;
              action = "drop";
            }
          ];
        })
        ++ (optional (caddyTargets != [ ]) {
          job_name = "caddy";
          sample_limit = 100000;
          static_configs = [
            { targets = caddyTargets; }
          ];
          metric_relabel_configs = dropSelfMetrics;
        })
        ++ (optional (postgresTargets != [ ]) {
          inherit sample_limit;
          job_name = "postgres";
          static_configs = [
            { targets = postgresTargets; }
          ];
          metric_relabel_configs = dropSelfMetrics;
        })
        ++ (optional (redisTargets != [ ]) {
          inherit sample_limit;
          job_name = "redis";
          static_configs = [
            { targets = redisTargets; }
          ];
          metric_relabel_configs = dropSelfMetrics;
        })
        ++ (optional (fail2banTargets != [ ]) {
          inherit sample_limit;
          job_name = "fail2ban";
          static_configs = [
            { targets = fail2banTargets; }
          ];
          metric_relabel_configs = dropSelfMetrics;
        })
        ++ (optional (processTargets != [ ]) {
          inherit sample_limit;
          job_name = "process";
          static_configs = [
            { targets = processTargets; }
          ];
          metric_relabel_configs = dropSelfMetrics;
        })
        ++ hostScrapeConfigs;
    };
  };
}
