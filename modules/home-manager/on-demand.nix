{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (builtins)
    filter
    isAttrs
    isList
    isString
    toJSON
    tryEval
    unsafeDiscardStringContext
    ;
  inherit (lib)
    attrByPath
    findFirst
    flatten
    getExe
    getName
    hm
    isDerivation
    length
    listToAttrs
    literalExpression
    mkEnableOption
    mkIf
    mkOption
    nameValuePair
    optional
    splitString
    toLower
    types
    unique
    ;
  inherit (types)
    listOf
    ints
    coercedTo
    package
    submodule
    str
    ;

  cfg = config.apps.onDemand;
  packageBin = getExe pkgs.on-demand;

  pkgOf = attr: attrByPath (splitString "." attr) null pkgs;

  # Desktop name from a `desktopItems`/`desktopItem` value.
  # Name stays context-free so the derivation never enters the closure.
  itemName =
    item:
    if isString item then
      baseNameOf (unsafeDiscardStringContext item)
    else if isAttrs item then
      item.name or (if item ? outPath then baseNameOf (unsafeDiscardStringContext item.outPath) else "")
    else
      "";

  evalDesktopFiles =
    pkg:
    let
      attrOr =
        name:
        let
          result = tryEval (pkg.${name} or null);
        in
        if result.success then result.value else null;
      rawItems = attrOr "desktopItems";
      rawSingle = attrOr "desktopItem";
      items = if isList rawItems then rawItems else [ ];
      single = if isAttrs rawSingle || isString rawSingle then [ rawSingle ] else [ ];
    in
    filter (name: name != "") (map itemName (items ++ single));

  samePackage =
    pkg: attr:
    let
      candidate = pkgOf attr;
    in
    candidate != null
    && isDerivation candidate
    && unsafeDiscardStringContext candidate.outPath == unsafeDiscardStringContext pkg.outPath;

  nixpkgsRev = inputs.nixpkgs.rev or null;
  manifestRev = if nixpkgsRev != null then nixpkgsRev else "unlocked";

  appType = coercedTo package (package: { inherit package; }) (
    submodule (
      { config, ... }:
      let
        pkg = config.package;
        defaultName =
          let
            pname = pkg.pname or "";
          in
          if pname != "" then pname else getName pkg;
        attrCandidates = filter (candidate: candidate != "") (
          unique (
            [
              config.name
              (pkg.pname or "")
              (pkg.meta.mainProgram or "")
            ]
            |> map (name: [
              name
              (toLower name)
            ])
            |> flatten
          )
        );
        resolvedAttr = findFirst (candidate: samePackage pkg candidate) config.name attrCandidates;
      in
      {
        options = {
          package = mkOption {
            type = package;
            description = "Package installed on first launch.";
          };

          name = mkOption {
            type = str;
            default = defaultName;
            defaultText = literalExpression "defaultName";
            description = ''
              Identifier used for the profile, state directory, and `on-demand run` argument.
              This value must be unique to all other on-demand applications.
            '';
          };

          attr = mkOption {
            type = str;
            default = resolvedAttr;
            defaultText = literalExpression "resolvedAttr";
            description = "nixpkgs attribute used for runtime installation. Override when auto-detection cannot find the package.";
          };

          binary = mkOption {
            type = str;
            default = pkg.meta.mainProgram or config.name;
            defaultText = literalExpression "pkg.meta.mainProgram or config.name";
            description = "Executable name inside the package's bin directory.";
          };

          desktopFile = mkOption {
            type = str;
            default = "";
            description = ''
              Desktop file name to prefer after install.
              If left empty derives candidates from package metadata.
            '';
          };

          pname = mkOption {
            type = str;
            default = pkg.pname or config.name;
            defaultText = literalExpression "pkg.pname or config.name";
            description = "Package name used when scoring desktop file candidates.";
          };

          displayName = mkOption {
            type = str;
            default = pkg.pname or config.name;
            defaultText = literalExpression "pkg.pname or config.name";
            description = "Name shown in the stub entry.";
          };

          comment = mkOption {
            type = str;
            default = pkg.meta.description or "On-demand application.";
            defaultText = literalExpression ''pkg.meta.description or "On-demand application.'';
            description = "Comment shown in the stub entry.";
          };

          categories = mkOption {
            type = listOf str;
            default = [ "Utility" ];
            description = "Categories shown for the stub entry.";
          };

          fallbackIcon = mkOption {
            type = str;
            default = "application-x-executable";
            description = "Icon used for the stub entry.";
          };
        };
      }
    )
  );

  manifest = {
    rev = manifestRev;
    run = packageBin;
    retentionDays = cfg.retentionDays;
    apps = listToAttrs (
      map (
        app:
        let
          exact = evalDesktopFiles app.package;
          derived = [
            "${app.pname}.desktop"
            "${app.binary}.desktop"
          ];
          override = optional (app.desktopFile != "") app.desktopFile;
        in
        nameValuePair app.name {
          installable = "nixpkgs#${app.attr}";
          desktopFiles = unique (override ++ exact ++ derived);
          inherit (app)
            binary
            displayName
            comment
            categories
            fallbackIcon
            pname
            ;
        }
      ) cfg.apps
    );
  };
in
{
  options.apps.onDemand = {
    enable = mkEnableOption "declared GUI applications installed on first launch" // {
      default = true;
    };

    retentionDays = mkOption {
      type = ints.positive;
      default = 7;
      description = "Days an installed on-demand app may stay unused before cleanup removes its profile.";
    };

    apps = mkOption {
      type = listOf appType;
      default = [ ];
      description = ''
        Declared GUI applications.
        Entries may be packages or attribute sets with a package plus overrides.
      '';
    };
  };

  config = mkIf (cfg.enable && cfg.apps != [ ]) {
    assertions = [
      {
        assertion = length (unique (map (app: app.name) cfg.apps)) == length cfg.apps;
        message = "`apps.onDemand.apps` `name` must be unique across entries";
      }
    ]
    ++ map (app: {
      assertion = samePackage app.package app.attr;
      message = "`apps.onDemand.${app.name}` nixpkgs attribute `${app.attr}` does not resolve to the declared package; set `attr` explicitly";
    }) cfg.apps;

    home.file.".local/state/on-demand/apps.json".text = toJSON manifest;

    home.activation.on-demand-sync = hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${packageBin} sync
    '';

    systemd.user.services.on-demand-cleanup = {
      Unit.Description = "Remove on-demand apps unused for ${toString cfg.retentionDays} days";

      Service = {
        Type = "oneshot";
        ExecStart = "${packageBin} cleanup";
      };
    };

    systemd.user.timers.on-demand-cleanup = {
      Unit.Description = "Daily on-demand app cleanup";

      Timer = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "15min";
      };

      Install.WantedBy = [ "timers.target" ];
    };

    user.files.persistence.directories = [ ".local/state/on-demand" ];
  };
}
