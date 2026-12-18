{
  self,
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (builtins)
    attrValues
    filter
    hasAttr
    ;
  inherit (lib)
    types
    splitString
    attrByPath
    isAttrs
    filterEmpty
    joinItems
    mkAfter
    mkIf
    mkOption
    mkEnableOption
    ;
  inherit (pkgs)
    coreutils
    systemd
    ;
  inherit (types)
    str
    nullOr
    ;

  #region Helper functions for working with the server cluster
  # Generic helpers parameterized by a primary-host option value
  isPrimaryHost =
    primaryHost: value:
    let
      cmp = if isAttrs value then value.host.name else value;
    in
    primaryHost == cmp;

  isThisPrimaryHost = primaryHost: isPrimaryHost primaryHost config;

  getPrimaryHostConfig =
    primaryHost:
    if primaryHost == null || !(hasAttr primaryHost self.nixosConfigurations) then
      null
    else if isThisPrimaryHost primaryHost then
      config
    else
      self.nixosConfigurations.${primaryHost}.config;

  getPrimaryHostAttr =
    primaryHost: attrPath:
    let
      primaryConfig = getPrimaryHostConfig primaryHost;
    in
    if primaryConfig == null then null else attrByPath (splitString "." attrPath) null primaryConfig;

  # IO primary helpers (delegating to generic helpers)
  isIOPrimaryHost = isPrimaryHost config.server.ioPrimaryHost;

  isThisIOPrimaryHost = isThisPrimaryHost config.server.ioPrimaryHost;

  primaryIOHostConfig = getPrimaryHostConfig config.server.ioPrimaryHost;

  getIOPrimaryHostAttr = getPrimaryHostAttr config.server.ioPrimaryHost;

  identityDomain =
    let
      resolved = getPrimaryHostAttr config.server.authPrimaryHost "server.identity.domain";
    in
    if resolved != null then resolved else config.server.identity.domain;

  # Monitoring primary helpers (still inline)
  isMonitoringPrimaryHost =
    value:
    let
      cmp = if isAttrs value then value.host.name else value;
    in
    config.server.monitoringPrimaryHost == cmp;

  isThisMonitoringPrimaryHost = isMonitoringPrimaryHost config;

  serverConfigurations =
    attrValues self.nixosConfigurations
    |> map (host: host.config)
    |> filter (cfg: cfg.host.device.role == "server");

  /*
    Get attributes from all server configurations.
    All empty values (null, empty lists, empty attrsets) are filtered out.
  */
  getAllAttrs =
    attrPath:
    serverConfigurations |> map (cfg: attrByPath (splitString "." attrPath) null cfg) |> filterEmpty;

  /*
    Same as `getAllAttrs` but with a function that is applied to each value before returning.

    This function takes two arguments: the attribute value and the server configuration it was taken from.
    If the function returns null, an empty list or an empty attrset, the value will be filtered out.
  */
  getAllAttrsFunc =
    attrPath: func:
    serverConfigurations
    |> map (cfg: func (attrByPath (splitString "." attrPath) null cfg) cfg)
    |> filterEmpty;

  /*
    Get attributes from all servers except the current one.
    See `getAllAttrs` for details.
  */
  getOtherAttrs =
    attrPath:
    serverConfigurations
    |> filter (cfg: cfg.host.name != config.host.name)
    |> map (cfg: attrByPath (splitString "." attrPath) null cfg)
    |> filterEmpty;

  /*
    Same as `getOtherAttrs` but with a function that is applied to each value before returning.
    See `getAllAttrsFunc` for details.
  */
  getOtherAttrsFunc =
    attrPath: func:
    serverConfigurations
    |> filter (cfg: cfg.host.name != config.host.name)
    |> map (cfg: func (attrByPath (splitString "." attrPath) null cfg) cfg)
    |> filterEmpty;

  /*
    Collect attributes from all server configurations.
    All empty values (null, empty lists, empty attrsets) are filtered out.

    If the result is an attribute set it will be merged into a single attribute set,
    however if there are conflicting keys in the attribute sets an error will be thrown.
  */
  collectAllAttrs = attrPath: getAllAttrs attrPath |> joinItems;

  /*
    Same as `collectAllAttrs` but with a function that is applied to each value before collecting.

    This function takes two arguments: the attribute value and the server configuration it was taken from.
    If the function returns null, an empty list or an empty attrset, the value is filtered out.
  */
  collectAllAttrsFunc = attrPath: func: getAllAttrsFunc attrPath func |> joinItems;

  /*
    Collect attributes from all servers except the current one.
    See `collectAllAttrs` for details.
  */
  collectOtherAttrs = attrPath: getOtherAttrs attrPath |> joinItems;

  /*
    Same as `collectOtherAttrs` but with a function that is applied to each value before collecting.
    See `collectAllAttrsFunc` for details.
  */
  collectOtherAttrsFunc = attrPath: func: getOtherAttrsFunc attrPath func |> joinItems;

  # Returns a list of server hostnames where the function returns true,
  # excluding the given primary host.
  getOthersWhereExcept =
    primaryHost: func:
    serverConfigurations
    |> filter (cfg: !(isPrimaryHost primaryHost cfg))
    |> filter func
    |> map (cfg: cfg.host.name);

  getOthersWhere = getOthersWhereExcept config.server.ioPrimaryHost;
  #endregion

  # Journald configuration limits — defined once to prevent drift between
  # the daemon config (extraConfig) and the activation vacuum script.
  journalMaxUse = "256M";
  # 1/8 of SystemMaxUse so journald can retain ~7 rotated files at a time.
  # Setting SystemMaxFileSize equal to SystemMaxUse prevents rotation entirely.
  journalMaxFileSize = "32M";
  journalKeepFree = "512M";
  journalRetentionSec = "7day";
  # Slightly under SystemMaxUse so the activation vacuum doesn't fight
  # journald's runtime limit when new logs arrive immediately after cleanup.
  journalVacuumSize = "250M";

  importModule =
    path: inherits:
    import path (
      {
        inherit
          isIOPrimaryHost
          isThisIOPrimaryHost
          isMonitoringPrimaryHost
          isThisMonitoringPrimaryHost
          primaryIOHostConfig
          getIOPrimaryHostAttr
          identityDomain

          isPrimaryHost
          isThisPrimaryHost
          getPrimaryHostConfig
          getPrimaryHostAttr
          getOthersWhereExcept

          getAllAttrs
          getAllAttrsFunc
          getOtherAttrs
          getOtherAttrsFunc
          collectAllAttrs
          collectAllAttrsFunc
          collectOtherAttrs
          collectOtherAttrsFunc
          getOthersWhere

          serverConfigurations

          importModule
          ;
      }
      // inherits
    );
in
{
  imports = [
    (importModule ./database { })
    (importModule ./identity { })
    (importModule ./monitoring { })
    (importModule ./proxy { })
    (importModule ./dashboard.nix { })
    (importModule ./fail2ban.nix { })
    ./ssh-shell
    ./storage
    ./atuin.nix
    ./distributed-builds.nix
    ./image.nix
    ./network.nix
  ];

  options.server = {
    enable = mkEnableOption "enable the server module";

    ioPrimaryHost = mkOption {
      type = nullOr str;
      default = null;
      description = ''
        Which host is the primary coordinator for IO in the cluster.

        This host will run the primary instances of databases,
        Operate the reverse proxy for handling incoming traffic,
        and will run the MinIO distributed storage cluster's master node.
      '';
    };

    monitoringPrimaryHost = mkOption {
      type = nullOr str;
      default = null;
      description = ''
        Which host is the primary collector for monitoring in the cluster.

        This host will run Prometheus, Loki, Grafana, and Alertmanager
        for centralized observability of the entire server cluster.
      '';
    };

    databasePrimaryHost = mkOption {
      type = nullOr str;
      default = null;
      description = ''
        Which host is the primary coordinator for databases in the cluster.

        This host will run the primary database instances
        for centralized data persistence across the cluster.
      '';
    };

    storagePrimaryHost = mkOption {
      type = nullOr str;
      default = null;
      description = ''
        Which host is the primary coordinator for storage in the cluster.

        This host will run the primary file and block storage services
        for centralized data serving across the cluster.
      '';
    };

    authPrimaryHost = mkOption {
      type = nullOr str;
      default = null;
      description = ''
        Which host is the primary coordinator for authentication in the cluster.

        This host will run the primary authentication and authorization services
        for centralized identity management across the cluster.
      '';
    };
  };

  config = mkIf config.server.enable {
    # nh required dix in global path
    environment.systemPackages = [ pkgs.dix ];

    services.journald = {
      storage = "persistent";
      extraConfig = ''
        SystemMaxUse=${journalMaxUse}
        SystemMaxFileSize=${journalMaxFileSize}
        SystemKeepFree=${journalKeepFree}
        MaxRetentionSec=${journalRetentionSec}
      '';
    };

    # Vacuum existing journals on activation so the limits take effect immediately.
    # Without this, journald only enforces SystemMaxUse/SystemMaxFileSize/MaxRetentionSec
    # as new logs are written — existing oversized files are left untouched.
    system.activationScripts.journald-vacuum = mkAfter ''
      ${systemd}/bin/journalctl --vacuum-size=${journalVacuumSize} --vacuum-time=${journalRetentionSec} 2>&1 | ${coreutils}/bin/cat
    '';

  };
}
