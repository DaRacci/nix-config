{
  isThisPrimaryHost,
  getPrimaryHostAttr,

  getOtherAttrs,
  collectAllAttrs,
  collectOtherAttrs,
  collectOtherAttrsFunc,
  ...
}:
{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (builtins)
    attrNames
    attrValues
    concatLists
    concatStringsSep
    groupBy
    length
    readFile
    replaceStrings
    ;
  inherit (lib)
    filterAttrs
    isString
    listToAttrs
    mkAfter
    mkDefault
    mkIf
    mkMerge
    mkOption
    nameValuePair
    toUpper
    types
    unique
    literalExpression
    ;
  inherit (lib.mine) mkPostgresRolePass;
  inherit (pkgs)
    postgresql_17
    writeText
    ;
  inherit (types)
    attrsOf
    int
    nullOr
    path
    str
    submodule
    ;

  cfg = config.server.database.postgres;

  postgresPort = getPrimaryHostAttr config.server.databasePrimaryHost "services.postgresql.settings.port";
  allDatabaseNames = collectAllAttrs "server.database.postgres" |> attrNames;

  hasPostgresDatabases = length (attrNames cfg) > 0;
  anyConfiguredPostgresAnywhere =
    (collectAllAttrs "server.database.postgres" |> attrNames |> length) > 0;
in
{
  options.server.database.postgres = mkOption {
    default = { };
    type = attrsOf (
      submodule (
        { name, ... }:
        {
          options = {
            database = mkOption {
              type = str;
              default = name;
              readOnly = true;
            };

            host = mkOption {
              type = str;
              default = config.server.database.host;
              defaultText = literalExpression ''
                config.server.database.host
              '';
              readOnly = true;
            };

            port = mkOption {
              type = int;
              default = postgresPort;
              defaultText = literalExpression ''
                config.server.database.postgres.${name}.port
              '';
              readOnly = true;
            };

            user = mkOption {
              type = str;
              default = name;
              readOnly = true;
            };

            password = mkOption {
              default = { };
              type = submodule {
                options = {
                  path = mkOption {
                    type = path;
                    default =
                      config.sops.secrets."POSTGRES/${
                        toUpper config.server.database.postgres.${name}.database |> replaceStrings [ "-" ] [ "_" ]
                      }_PASSWORD".path;
                    defaultText = literalExpression ''
                      config.sops.secrets."POSTGRES/''${
                        toUpper config.server.database.postgres.''${name}.database |> replaceStrings [ "-" ] [ "_" ]
                      }_PASSWORD".path;
                    '';
                    readOnly = true;
                  };

                  owner = mkOption {
                    type = nullOr str;
                    default = null;
                  };

                  group = mkOption {
                    type = nullOr str;
                    default = null;
                  };
                };
              };
            };
          };
        }
      )
    );
  };

  config = mkMerge [
    (mkIf (isThisPrimaryHost config.server.databasePrimaryHost && anyConfiguredPostgresAnywhere) {
      assertions = [
        (
          let
            duplicateDatabaseNames =
              allDatabaseNames
              |> groupBy (v: v)
              |> filterAttrs (_: names: (length names) > 1)
              |> attrNames;
          in
          {
            assertion = length duplicateDatabaseNames == 0;
            message = "Duplicate database names found: ${toString duplicateDatabaseNames}";
          }
        )
      ];

      services.postgresql = rec {
        ensureDatabases = allDatabaseNames;

        ensureUsers = map (database: {
          name = database;
          ensureDBOwnership = true;
        }) ensureDatabases;

        # Some modules configure initialScripts for postgres so we should ensure they are executed
        initialScript =
          getOtherAttrs "services.postgresql.initialScript"
          |> map readFile
          |> concatStringsSep "\n"
          |> writeText "init-postgresql-script";

        settings = {
          shared_preload_libraries =
            collectOtherAttrsFunc "services.postgresql.settings.shared_preload_libraries" (
              preload: _: if isString preload then [ preload ] else preload
            )
            |> unique;
        };

        extensions =
          ps:
          getOtherAttrs "services.postgresql.extensions"
          |> map (ext: ext ps)
          |> concatLists
          |> unique;
      };

      systemd.services.postgresql-setup = {
        postStart = mkAfter (
          [
            (getOtherAttrs "systemd.services.postgresql-setup.postStart")
            (
              collectAllAttrs "server.database.postgres"
              |> attrValues
              |> map (database: mkPostgresRolePass database.user database.password.path)
            )
          ]
          |> concatLists
          |> concatStringsSep "\n"
        );

        serviceConfig.ExecStartPost = collectOtherAttrs "systemd.services.postgresql-setup.serviceConfig.ExecStartPost";
      };
    })

    (mkIf (isThisPrimaryHost config.server.databasePrimaryHost || hasPostgresDatabases) {
      sops.secrets =
        attrValues cfg
        |> map (
          db:
          nameValuePair "POSTGRES/${toUpper db.database |> replaceStrings [ "-" ] [ "_" ]}_PASSWORD" {
            owner = mkIf (db.password.owner != null) db.password.owner;
            group = mkIf (db.password.group != null) db.password.group;
          }
        )
        |> listToAttrs;
    })

    (mkIf (!isThisPrimaryHost config.server.databasePrimaryHost && hasPostgresDatabases) {
      assertions = [
        {
          assertion = !config.services.postgresql.enable;
          message = ''
            PostgreSQL is enabled & has databases configured, but you are not the database primary host.
            If this is on purpose and you want the database primary host to manage these, set `services.postgresql.enable` to `false`.

            Configured databases: ${toString config.services.postgresql.ensureDatabases}
          '';
        }
      ];

      services.postgresql.package = mkDefault postgresql_17;
    })
  ];
}
