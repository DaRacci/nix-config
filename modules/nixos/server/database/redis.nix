{
  isThisPrimaryHost,
  getPrimaryHostAttr,
  getOthersWhereExcept,
  collectAllAttrs,
  ...
}:
{
  self,
  config,
  lib,
  ...
}:
let
  inherit (builtins)
    attrNames
    attrValues
    concatStringsSep
    length
    listToAttrs
    ;
  inherit (lib)
    mkOption
    mkMerge
    mkIf
    nameValuePair
    types
    mapAttrsToList
    literalExpression
    unique
    ;
  inherit (types)
    attrsOf
    submodule
    str
    int
    ;

  cfg = config.server.database.redis;

  staticDbIdMappings = self.data.redis.mappings;

  redisPort = (getPrimaryHostAttr config.server.databasePrimaryHost "services.redis.servers")."".port;
  hasRedisInstances = length (attrNames cfg) > 0;
  allRedisInstances = collectAllAttrs "server.database.redis";
  allRedisPrefixNames = allRedisInstances |> attrNames;
  anyConfiguredRedisAnywhere = (allRedisInstances |> attrNames |> length) > 0;
  serversWithRedis = getOthersWhereExcept config.server.databasePrimaryHost (
    cfg: (attrNames cfg.server.database.redis) != [ ]
  );
in
{
  options.server.database.redis = mkOption {
    default = { };
    type = attrsOf (
      submodule (
        { name, ... }:
        {
          options = {
            prefix = mkOption {
              type = str;
              default = name;
              readOnly = true;
            };

            database_id = mkOption {
              type = int;
              default = staticDbIdMappings.${name} or (-1);
              defaultText = literalExpression ''
                staticDbIdMappings.${name} or (-1)
              '';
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
              default = redisPort;
              defaultText = literalExpression ''
                (getPrimaryHostAttr config.server.databasePrimaryHost "services.redis.servers")."".port
              '';
              readOnly = true;
            };
          };
        }
      )
    );
  };

  config = mkMerge [
    (mkIf (isThisPrimaryHost config.server.databasePrimaryHost && anyConfiguredRedisAnywhere) {
      assertions = [
        {
          assertion = length allRedisPrefixNames <= 16;
          message = ''
            You have configured ${toString (length allRedisPrefixNames)} Redis instances,
            but Redis only supports 16 databases (0-15). Please reduce the number of configured
            Redis instances to at most 16.

            Configured redis instances: ${concatStringsSep ", " allRedisPrefixNames}
          '';
        }
        {
          assertion =
            (attrNames staticDbIdMappings |> length) == (attrValues staticDbIdMappings |> unique |> length);
          message = ''
            You have configured duplicate static database_id mappings for Redis instances.
            Each Redis client must have a unique database_id mapping to avoid conflicts.

            Configured static mappings: ${
              attrNames staticDbIdMappings
              |> map (name: "${name} -> ${toString staticDbIdMappings.${name}}")
              |> concatStringsSep ", "
            }
          '';
        }
      ];

      sops.secrets."REDIS/PASSWORD" =
        let
          cfg = config.services.redis.servers."";
        in
        {
          owner = cfg.user;
          inherit (cfg) group;
        };

      services.redis.servers."" = {
        enable = true;
        openFirewall = false;
        bind = null;
        requirePassFile = config.sops.secrets."REDIS/PASSWORD".path;
      };

      server.network.openPortsForSources = listToAttrs (
        map (host: nameValuePair host { tcp = [ redisPort ]; }) serversWithRedis
      );
    })

    (mkIf (!isThisPrimaryHost config.server.databasePrimaryHost && hasRedisInstances) {
      assertions = [
        {
          assertion = !(config.services.redis.servers ? "" && config.services.redis.servers."".enable);
          message = ''
            Redis is enabled & has instances, but you have configured databases for management with a Database Primary Host.
            If this is on purpose and you want the database primary host to manage these, set `services.redis.enable` to `false`.

            Configured redis instances: ${attrNames config.services.redis.servers |> concatStringsSep ", "}
          '';
        }
      ]
      ++ (
        attrNames cfg
        |> map (name: {
          assertion = staticDbIdMappings ? ${name};
          message = ''
            Redis instance "${name}" does not have a static database_id mapping configured in `data/redis/mappings.json`.

            Run `update-redis-mappings` to automatically generate and insert the required mappings.

            Configured static mappings: ${
              staticDbIdMappings
              |> mapAttrsToList (prefix: id: "${prefix} -> ${toString id}")
              |> concatStringsSep ", "
            }
          '';
        })
      );
    })
  ];
}
