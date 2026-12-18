{
  isThisPrimaryHost,
  getPrimaryHostAttr,
  getOthersWhereExcept,
  ...
}:
{
  config,
  pkgs,
  lib,
  hostDirectory,
  self,
  inputs,
  importExternals ? true,
  ...
}:
let
  inherit (builtins)
    attrNames
    filter
    length
    ;
  inherit (lib)
    escapeShellArgs
    getExe'
    hasSuffix
    mkIf
    mkMerge
    mkOption
    optional
    types
    unique
    ;
  inherit (pkgs)
    toybox
    wait-for-db-tools
    ;
  inherit (types)
    str
    listOf
    ;

  cfg = config.server.database;

  clusterDomain = self.data.network.cluster.domain;
  serversWithDatabases =
    getOthersWhereExcept config.server.databasePrimaryHost (
      cfg: (attrNames cfg.server.database.postgres) != [ ] || (attrNames cfg.server.database.redis) != [ ]
    )
    |> map (name: "${name}.${clusterDomain}");
  thisHostHasPostgresDatabases = length (attrNames cfg.postgres) > 0;
  thisHostHasRedisDatabases = length (attrNames cfg.redis) > 0;
  thisHostHasDatabaseDependencies = thisHostHasPostgresDatabases || thisHostHasRedisDatabases;

  guardianPort = 9876;
  dbHostname = cfg.host;
  postgresPort = getPrimaryHostAttr config.server.databasePrimaryHost "services.postgresql.settings.port";
  redisPort = (getPrimaryHostAttr config.server.databasePrimaryHost "services.redis.servers")."".port;

  guardianSopsFile = service: name: {
    sopsFile = "${hostDirectory}/service-guardian-tls/${name}";
    format = "binary";
    restartUnits = [ service ];
  };

  waitForDbPrimaryCommand = escapeShellArgs [
    (getExe' wait-for-db-tools "wait-for-db-primary")
    cfg.host
  ];
  waitForDatabasesCommand = escapeShellArgs [
    (getExe' wait-for-db-tools "wait-for-db-databases")
    dbHostname
    (if thisHostHasPostgresDatabases then toString postgresPort else "")
    (if thisHostHasRedisDatabases then toString redisPort else "")
  ];
in
{
  imports = optional importExternals inputs.systemd-service-guardian.nixosModules.default;

  options.server.database = {
    dependentServices = mkOption {
      type = listOf str;
      default = [ ];
      description = ''
        List of systemd service names that depend on databases.
        These services will be automatically bound to the db-databases.target
        and will stop/start when databases become unavailable/available.
      '';
      apply = map (n: if hasSuffix ".service" n then n else "${n}.service");
    };

    guardian.allowedClientCommonNames = mkOption {
      type = listOf str;
      default = [ "db-guardian-coordinator" ];
      description = ''
        Client certificate common names the guardian accepts.
        Guardian leaves are issued only by the DB Guardian intermediate CA, so this list
        decides which of those client identities may drive the database availability target.
      '';
    };
  };

  config = mkMerge [
    {
      assertions = [
        {
          assertion = cfg.guardian.allowedClientCommonNames != [ ];
          message = "server.database.guardian.allowedClientCommonNames must not be empty";
        }
      ];
    }
    (mkIf (!isThisPrimaryHost config.server.databasePrimaryHost && thisHostHasDatabaseDependencies) {
      sops.secrets = {
        "service-guardian/CA_CERT" = guardianSopsFile "service-guardian.service" "CA_CERT";
        "service-guardian/SERVER_CERT" = guardianSopsFile "service-guardian.service" "SERVER_CERT";
        "service-guardian/SERVER_KEY" = guardianSopsFile "service-guardian.service" "SERVER_KEY";
      };

      server = {
        network.openPortsForSources.${config.server.databasePrimaryHost}.tcp = [ guardianPort ];

        database.dependentServices =
          config.server.database.postgres // config.server.database.redis
          |> attrNames
          |> unique
          |> filter (n: config.systemd.services ? ${n})
          |> map (n: "${n}.service");
      };

      # Target that represents "database primary services are online"
      # Services bind to this target to be controlled by database availability
      systemd.targets.db-databases = {
        description = "Database Primary Services Online";
        after = [
          "network-online.target"
          "wait-for-db-databases.service"
        ];
        wants = [ "network-online.target" ];
        # Start at boot, and again whenever the readiness check restarts.
        # bindsTo stops this target when the check stops, so without the second wantedBy a restarted check would leave the target down.
        wantedBy = [
          "multi-user.target"
          "wait-for-db-databases.service"
        ];
        bindsTo = [ "wait-for-db-databases.service" ];
        partOf = [ "multi-user.target" ];
        requiredBy = cfg.dependentServices;
        upholds = cfg.dependentServices;
      };

      services.service-guardian.server = {
        enable = true;
        address = "::";
        port = guardianPort;
        target = "db-databases.target";
        allowedClientCommonNames = cfg.guardian.allowedClientCommonNames;
        openFirewall = false;
        credentials = {
          caCertFile = config.sops.secrets."service-guardian/CA_CERT".path;
          serverCertFile = config.sops.secrets."service-guardian/SERVER_CERT".path;
          serverKeyFile = config.sops.secrets."service-guardian/SERVER_KEY".path;
        };
      };

      systemd.services = {
        wait-for-db-primary = {
          description = "Wait for database primary host to become reachable";
          after = [ "dhcpd.service" ];
          wants = [
            "network.target"
            "dhcpd.service"
          ];
          before = [ "network-online.target" ];
          wantedBy = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = waitForDbPrimaryCommand;
          };
        };

        wait-for-db-databases = {
          description = "Wait for database primary services to become available";
          after = [
            "network-online.target"
            "wait-for-db-primary.service"
          ];
          wants = [ "network-online.target" ];
          requires = [ "wait-for-db-primary.service" ];
          path = [
            toybox
          ]
          ++ (optional thisHostHasPostgresDatabases (
            getPrimaryHostAttr config.server.databasePrimaryHost "services.postgresql.package"
          ))
          ++ (optional thisHostHasRedisDatabases (
            getPrimaryHostAttr config.server.databasePrimaryHost "services.redis.package"
          ));

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "5min";
            ExecStart = waitForDatabasesCommand;
          };
        };
      };
    })

    (mkIf (isThisPrimaryHost config.server.databasePrimaryHost && (length serversWithDatabases) > 0) {
      sops.secrets = {
        "service-guardian/CA_CERT" = guardianSopsFile "service-guardian-coordinator.service" "CA_CERT";
        "service-guardian/CLIENT_CERT" =
          guardianSopsFile "service-guardian-coordinator.service" "CLIENT_CERT";
        "service-guardian/CLIENT_KEY" =
          guardianSopsFile "service-guardian-coordinator.service" "CLIENT_KEY";
      };

      services.service-guardian.client = {
        enable = true;
        hosts = serversWithDatabases;
        port = guardianPort;
        credentials = {
          caCertFile = config.sops.secrets."service-guardian/CA_CERT".path;
          clientCertFile = config.sops.secrets."service-guardian/CLIENT_CERT".path;
          clientKeyFile = config.sops.secrets."service-guardian/CLIENT_KEY".path;
        };
      };

      # Database shutdown stops the coordinator, which drains the clients first.
      # A database start brings it back, so the clients are started again.
      systemd.services.service-guardian-coordinator = {
        after = [
          "postgresql.service"
          "redis.service"
        ];
        bindsTo = [
          "postgresql.service"
          "redis.service"
        ];
        partOf = [
          "postgresql.service"
          "redis.service"
        ];
        wantedBy = [
          "multi-user.target"
          "postgresql.service"
          "redis.service"
        ];
      };
    })
  ];
}
