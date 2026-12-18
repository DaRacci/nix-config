{
  isThisPrimaryHost,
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
    attrNames
    length
    toJSON
    ;
  inherit (lib) mkIf;

  cfg = config.server.monitoring;

  hasRedisInstances = (collectAllAttrs "server.database.redis" |> attrNames |> length) > 0;
in
{
  config =
    mkIf
      (
        cfg.enable
        && cfg.exporters.redis.enable
        && isThisPrimaryHost config.server.databasePrimaryHost
        && hasRedisInstances
      )
      {
        sops.templates."redis-exporter-password".content = toJSON {
          "redis://localhost:16379" = config.sops.placeholder."REDIS/PASSWORD";
        };

        services.prometheus.exporters.redis = {
          enable = true;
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
