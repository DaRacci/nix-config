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
  inherit (lib) mkIf mkAfter;

  cfg = config.server.monitoring;

  hasPostgresDatabases =
    (collectAllAttrs "server.database.postgres" |> builtins.attrNames |> builtins.length) > 0;
in
{
  config =
    mkIf (cfg.enable && cfg.exporters.postgres.enable && isThisIOPrimaryHost && hasPostgresDatabases)
      {
        services = {
          prometheus.exporters.postgres = {
            enable = true;
            port = cfg.exporters.postgres.port;
            listenAddress = "[::]";
          };

          postgresql = {
            ensureUsers = [
              {
                name = "postgres-exporter";
              }
            ];
          };
        };

        systemd.services.postgresql-setup.postStart = mkAfter ''
          psql -tA <<'EOF'
            DO $$
            BEGIN
              GRANT pg_monitor to postgres_exporter;
            END $$;
          EOF
        '';

        server.network.openPortsForSources.${config.server.monitoringPrimaryHost}.tcp = [
          config.services.prometheus.exporters.postgres.port
        ];
      };
}
