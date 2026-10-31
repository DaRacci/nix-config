# This is a special configuration file that will be used to define
# special options across all NixOS Configurations in this flake.
#
# The most common use case will be for designating certain machines as
# primaries for different services such as databases.
#
# Options in the file will be parsed to each system via specialArgs during their
# declaration in the flake-module.nix file, this file serves only to define those options.
{
  self,
  lib,
  ...
}:
let
  inherit (lib) builders types mkOption;
  inherit (builders) getHostsByType;
  inherit (types)
    attrsOf
    listOf
    enum
    str
    ;
  inherit (builtins)
    attrNames
    concatMap
    elem
    fromJSON
    isAttrs
    listToAttrs
    pathExists
    readFile
    ;
  inherit (lib)
    any
    nameValuePair
    toLower
    ;

  hostsByType = getHostsByType self;
  serverHostnamesEnum = enum hostsByType.server;

  hostReports = concatMap (
    deviceType:
    map (host: {
      inherit host;
      path = "${self}/hosts/${deviceType}/${host}/facter.json";
    }) hostsByType.${deviceType}
  ) (attrNames hostsByType);

  acceleratorFromReport =
    report:
    let
      cards = report.hardware.graphics_card or [ ];
      vendorHex =
        card:
        let
          vendor = card.vendor or "";
        in
        if isAttrs vendor then toLower (vendor.hex or "") else "";
      isNvidia = card: elem "nvidia" (card.driver_modules or [ ]) || vendorHex card == "10de";
      isAmd = card: elem "amdgpu" (card.driver_modules or [ ]) || vendorHex card == "1002";
      hasNvidia = any isNvidia cards;
      hasAmd = any isAmd cards;
    in
    # CUDA wins on dual-GPU hosts, because OpenMPI asserts against both.
    if hasNvidia then
      [ "cuda" ]
    else if hasAmd then
      [ "rocm" ]
    else
      [ ];

  facterAccelerators = listToAttrs (
    concatMap (
      entry:
      if pathExists entry.path then
        [ (nameValuePair entry.host (acceleratorFromReport (fromJSON (readFile entry.path)))) ]
      else
        [ ]
    ) hostReports
  );
in
{
  options.allocations = {
    accelerators = mkOption {
      type = attrsOf (
        listOf (enum [
          "cuda"
          "rocm"
        ])
      );
      default = facterAccelerators;
      defaultText = "detected from each host's facter.json";
      description = ''
        Define hardware accelerators allocated to a machine by hostname.

        The attribute names are hostnames, and the values are lists of
        accelerator types assigned to that host.

        Defaults to the GPU vendors detected in each host's `facter.json`.
      '';
      example = {
        cudaAndRocmHost = [
          "cuda"
          "rocm"
        ];
        onlyRocm = [ "rocm" ];
        nothing = [ ]; # This could be omitted.
      };
    };

    hostTypes = mkOption {
      type = attrsOf (listOf str);
      readOnly = true;
      description = ''
        An Attribute set defining hostnames by their device type.
        The attribute names are device types, and the values are lists of
        hostnames assigned to that device type.
      '';
      example = {
        server = [
          "nixbuild1"
          "nixbuild2"
        ];
        desktop = [
          "workstation1"
        ];
      };
      default = hostsByType;
    };

    server = {
      ioPrimaryCoordinator = mkOption {
        type = serverHostnamesEnum;
        description = ''
          Designate a server to act as the Primary I/O coordinator
        '';
      };

      monitoringPrimaryHost = mkOption {
        type = serverHostnamesEnum;
        description = ''
          Designate a server to act as the primary monitoring collector.

          This host will run Prometheus, Loki, Grafana, and Alertmanager
          for centralized observability of the entire server cluster.
        '';
      };

      databasePrimaryHost = mkOption {
        type = serverHostnamesEnum;
        description = ''
          Designate a server to act as the primary database host.

          This host will run PostgreSQL and related database services
          for the entire server cluster.
        '';
      };

      storagePrimaryHost = mkOption {
        type = serverHostnamesEnum;
        description = ''
          Designate a server to act as the primary storage host.

          This host will run SeaweedFS and related storage services
          for the entire server cluster.
        '';
      };

      authPrimaryHost = mkOption {
        type = serverHostnamesEnum;
        description = ''
          Designate a server to act as the primary authentication host.

          This host will run Kanidm and related identity services
          for the entire server cluster.
        '';
      };

      distributedBuilders = mkOption {
        type = listOf serverHostnamesEnum;
        default = [ ];
        description = ''
          List of servers that will act as remote builders for server-side distributed builds.
        '';
        example = [
          "nixbuild1"
          "nixbuild2"
        ];
      };
    };
  };

  config = { };
}
