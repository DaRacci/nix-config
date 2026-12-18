{
  self,
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (builtins)
    attrNames
    attrValues
    concatMap
    concatStringsSep
    filter
    mapAttrs
    ;
  inherit (lib)
    filterAttrs
    listToAttrs
    mergeAttrsList
    nameValuePair
    optional
    optionalString
    pipe
    unique
    ;
  inherit (lib.strings)
    hasPrefix
    hasSuffix
    ;
  inherit (pkgs) postgresql_17 postgresql_18;

  fromAllServers =
    runPipe:
    pipe self.nixosConfigurations (
      [
        # Exclude the current host
        (filterAttrs (name: _: name != config.system.name))
        # Extract the config from each host
        attrValues
        (map (host: host.config))
        # Filter to only servers
        (filter (config: config.host.device.role == "server"))
      ]
      ++ runPipe
    );

  clusterPostgresDatabases =
    fromAllServers [
      (map (hostConfig: {
        ${hostConfig.system.name} = hostConfig.server.database.postgres;
      }))
      mergeAttrsList
    ]
    // {
      ${config.system.name} = config.server.database.postgres;
    };

  declaringHosts = attrNames (filterAttrs (_: databases: databases != { }) clusterPostgresDatabases);

  databasePorts = [
    config.services.postgresql.settings.port
  ];

  postgresSources =
    host:
    [ "${self.data.network.cluster.hosts.${host}}/128" ]
    ++ optional (host == config.system.name) "127.0.0.1/32"
    ++ optional (host == config.system.name) "::1/128";

  postgresRule = address: db: "host  ${db.database}  ${db.user}  ${address}  scram-sha-256";

  clusterPostgresRules = unique (
    concatMap (
      host:
      concatMap (address: map (postgresRule address) (attrValues clusterPostgresDatabases.${host})) (
        postgresSources host
      )
    ) declaringHosts
  );
in
{
  services.metrics = {
    upgradeStatus.enable = false;
    hacompanion.enable = false;
  };

  server = {
    database.postgres.postgres = { };
    dashboard.items.pgadmin = {
      title = "pgAdmin";
      icon = "mdi-database";
      url = "https://pgadmin.${self.data.site.domain}/";
    };

    proxy.virtualHosts.pgadmin = {
      ports = [ config.services.pgadmin.port ];
      extraConfig = ''
        reverse_proxy http://localhost:${toString config.services.pgadmin.port}
      '';
    };
  };

  services = {
    postgresql = {
      enable = true;
      package = postgresql_17;
      enableJIT = true;
      enableTCPIP = true;

      extensions = ps: [ ps.system_stats ];

      authentication = ''
        # TYPE  DATABASE  USER  ADDRESS   AUTH-METHOD   [AUTH-OPTIONS]
        local   all       all             peer
      ''
      + optionalString (clusterPostgresRules != [ ]) (
        "\n" + concatStringsSep "\n" clusterPostgresRules + "\n"
      );

      settings = {
        password_encryption = "scram-sha-256";
        search_path = "\"$user\", public, vectors";
      };
    };

    postgresqlBackup = {
      enable = true;
      compression = "zstd";
      compressionLevel = 12;
      startAt = "*-*-* 03:00:00";
      location = "/var/lib/postgresql/backup";
      databases = config.services.postgresql.ensureDatabases;
    };

    pgadmin = {
      enable = true;
      initialEmail = self.data.site.adminEmail;
      initialPasswordFile = config.sops.secrets."PGADMIN_PASSWORD".path;
      settings = {
        DEFAULT_SERVER = "::";
        DEFAULT_BINARY_PATHS = {
          pg-17 = "${postgresql_17}/bin";
          pg-18 = "${postgresql_18}/bin";
        };
      };
    };
  };

  sops.secrets = {
    PGADMIN_PASSWORD = {
      owner = config.users.users.pgadmin.name;
      group = config.users.groups.pgadmin.name;
      mode = "0400";
      restartUnits = [ "pgadmin.service" ];
    };

    "POSTGRES/POSTGRES_PASSWORD" = {
      owner = config.users.users.postgres.name;
      group = config.users.groups.postgres.name;
      mode = "0400";
      restartUnits = [ "postgresql.service" ];
    };
  }
  // fromAllServers [
    (map (config: config.sops.secrets))
    mergeAttrsList
    (filterAttrs (
      _name: secret: hasPrefix "POSTGRES/" secret.name && hasSuffix "_PASSWORD" secret.name
    ))
    (mapAttrs (
      _: value:
      (removeAttrs value [
        "sopsFile"
        "sopsFileHash"
      ])
      // {
        sopsFile = config.sops.defaultSopsFile;
        owner = config.users.users.postgres.name;
        group = config.users.groups.postgres.name;
        mode = "0400";
        restartUnits = [ "postgresql.service" ];
      }
    ))
  ];

  server.network.openPortsForSources = listToAttrs (
    map (host: nameValuePair host { tcp = databasePorts; }) declaringHosts
  );
}
