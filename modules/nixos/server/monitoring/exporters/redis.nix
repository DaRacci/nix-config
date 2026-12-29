{
  isThisIOPrimaryHost,
  collectAllAttrs,
  ...
}:
{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkIf;

  cfg = config.server.monitoring;

  hasRedisInstances =
    (collectAllAttrs "server.database.redis" |> builtins.attrNames |> builtins.length) > 0;
in
{
  config =
    mkIf (cfg.enable && cfg.exporters.redis.enable && isThisIOPrimaryHost && hasRedisInstances)
      {
        sops.templates."redis-exporter-password".content = builtins.toJSON {
          "redis://localhost:16379" = config.sops.placeholder."REDIS/PASSWORD";
        };

        services.prometheus.exporters.redis = {
          enable = true;
          port = cfg.exporters.redis.port;
          listenAddress = "[::]";
          extraFlags = [
            "--redis.password-file %d/redis-password"
          ];
        };

        server.network.openPortsForSources.${config.server.monitoringPrimaryHost}.tcp = [
          config.services.prometheus.exporters.redis.port
        ];

        systemd.services.prometheus-redis-exporter.serviceConfig.LoadCredential = [
          "redis-password:${config.sops.templates."redis-exporter-password".path}"
        ];
      };
}
