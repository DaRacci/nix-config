{
  self,
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (lib)
    filterAttrs
    flatten
    genAttrs
    nameValuePair
    removeSuffix
    ;
  inherit (builtins)
    elem
    head
    filter
    attrNames
    attrValues
    listToAttrs
    ;
  inherit (lib.builders) readDirNoCommons mkSystem getHostsByType;

  hostsByType = getHostsByType self;
  hostNames = hostsByType |> attrValues |> flatten;

  userHosts =
    readDirNoCommons "${self}/home"
    |> map (
      user:
      nameValuePair user (
        readDirNoCommons "${self}/home/${user}"
        |> map (file: removeSuffix ".nix" file)
        |> filter (rootFile: elem rootFile hostNames)
      )
    )
    |> flatten
    |> listToAttrs;

  allocations = {
    server = {
      ioPrimaryCoordinator = "nixio";
      monitoringPrimaryHost = "nixmon";
      distributedBuilders = [ "nixserv" ];
    };
  };

  nixosConfigurations = genAttrs hostNames (
    hostName:
    mkSystem hostName {
      inherit self inputs;
      inherit (config) allocations;
      deviceType =
        hostsByType
        |> filterAttrs (_: v: elem hostName v)
        |> attrNames
        |> head;
      deviceUsers = userHosts |> filterAttrs (_: v: elem hostName v) |> attrNames;
    }
  );

  serverHostNames = hostsByType.server or [ ];

  metricsProvisionPlan = {
    client = {
      host = allocations.server.monitoringPrimaryHost;
      commonName = "prometheus-metrics";
    };
    hosts =
      serverHostNames
      |> filter (name: nixosConfigurations.${name}.config.server.monitoring.enable)
      |> map (
        name:
        let
          mon = nixosConfigurations.${name}.config.server.monitoring;
          clusterDomain = self.data.network.cluster.domain;
        in
        {
          inherit name;
          sans = [
            name
            "${name}.localdomain"
            "${name}.${clusterDomain}"
          ];
          exporters = filterAttrs (_: v: v.enable) mon.exporters |> attrNames;
        }
      );
  };
in
{
  inherit allocations;

  flake = {
    inherit allocations nixosConfigurations metricsProvisionPlan;
  };
}
