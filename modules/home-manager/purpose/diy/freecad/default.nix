{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    all
    attrValues
    concatLists
    concatMapStringsSep
    concatStringsSep
    escapeShellArg
    filter
    filterAttrs
    hasPrefix
    hm
    listToAttrs
    mapAttrs
    mapAttrsToList
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    nameValuePair
    optional
    optionalAttrs
    optionalString
    removePrefix
    types
    versions
    ;
  inherit (types)
    attrsOf
    bool
    either
    enum
    listOf
    nullOr
    package
    path
    port
    str
    submodule
    ;

  cfg = config.purpose.diy.cad.freecad;

  dataDir =
    if cfg.dataDir != null then
      cfg.dataDir
    else
      "${config.home.homeDirectory}/.local/share/FreeCAD/v${versions.major pkgs.freecad.version}-${versions.minor pkgs.freecad.version}";

  nixModDir =
    if cfg.nixModDir != null then
      cfg.nixModDir
    else
      "${config.home.homeDirectory}/.local/share/freecad/nix-mod";

  freecadDataDir = dataDir;
  macroDir = "${freecadDataDir}/Macro";

  knownAddons = {
    fasteners = {
      package = pkgs.freecad-fasteners;
      target = "Fasteners";
    };
  };

  addonType = submodule (
    { name, ... }:
    {
      options = {
        enable = mkOption {
          type = bool;
          default = true;
          description = "Whether this addon is provisioned.";
        };

        package = mkOption {
          type = nullOr package;
          default = knownAddons.${name}.package or null;
          description = "Prebuilt addon package exposing `passthru.freecadAddon`.";
        };

        source = mkOption {
          type = nullOr (either path package);
          default = null;
          description = "Upstream source tree for an addon without a curated package.";
        };

        subdir = mkOption {
          type = str;
          default = ".";
          description = "Directory inside `source` that becomes the addon root.";
        };

        target = mkOption {
          type = str;
          default = knownAddons.${name}.target or name;
          description = "Directory name used for copy/seed installs and diagnostics.";
        };

        mode = mkOption {
          type = enum [
            "link"
            "copy"
            "seed"
          ];
          default = "link";
          description = ''
            How the addon is exposed to FreeCAD:
            `link` passes the store path via `--module-path`,
            `copy` refreshes a writable copy on every activation,
            `seed` copies once and leaves it runtime-owned.
          '';
        };
      };
    }
  );

  macroType = submodule (_: {
    options = {
      enable = mkOption {
        type = bool;
        default = true;
        description = "Whether this macro unit is provisioned.";
      };

      files = mkOption {
        type = attrsOf path;
        default = { };
        description = "Target filename under `Macro/` to source file.";
      };

      mode = mkOption {
        type = enum [
          "link"
          "copy"
          "seed"
        ];
        default = "link";
        description = "How the macro files are placed.";
      };
    };
  });

  mcpAddon = {
    enable = true;
    package = pkgs.freecad-mcp;
    source = null;
    subdir = ".";
    target = "FreeCADMCP";
    mode = "link";
  };

  addonEntries =
    optionalAttrs cfg.mcp.enable {
      freecad-mcp = mcpAddon;
    }
    // cfg.addons;

  enabledAddons = filterAttrs (_: addon: addon.enable) addonEntries;

  addonSourcePath =
    name: addon:
    if addon.source != null then
      if addon.subdir == "." then "${addon.source}" else "${addon.source}/${addon.subdir}"
    else if addon.package != null then
      addon.package.passthru.freecadAddon or "${addon.package}/share/freecad/Mod/${addon.target}"
    else
      throw "Addon `${name}` needs either `package` or `source`.";

  resolvedAddons = mapAttrs (
    name: addon:
    addon
    // {
      sourcePath = addonSourcePath name addon;
      targetPath = "${nixModDir}/${addon.target}";
    }
  ) enabledAddons;

  writableAddons = filter (addon: addon.mode != "link") (attrValues resolvedAddons);

  modulePaths = mapAttrsToList (
    _: addon: if addon.mode == "link" then addon.sourcePath else addon.targetPath
  ) resolvedAddons;

  freecadPackage = pkgs.freecad.customize {
    name = "freecad-addons";
    modules = modulePaths;
  };

  enabledMacros = filterAttrs (_: macro: macro.enable && macro.files != { }) cfg.macros;

  macroFiles = concatLists (
    mapAttrsToList (
      _: macro:
      mapAttrsToList (file: source: {
        inherit file source;
        inherit (macro) mode;
      }) macro.files
    ) enabledMacros
  );

  linkedMacroFiles = filter (file: file.mode == "link") macroFiles;
  writableMacroFiles = filter (file: file.mode != "link") macroFiles;

  relativeMacroPath = file: removePrefix "${config.home.homeDirectory}/" "${macroDir}/${file}";

  mcpPackage = pkgs.freecad-mcp;

  mcpWrapper = pkgs.writeShellApplication {
    name = "freecad-mcp";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      ${optionalString (cfg.mcp.authTokenSecret != null) ''
        FREECAD_MCP_TOKEN="$(cat ${escapeShellArg config.sops.secrets.${cfg.mcp.authTokenSecret}.path})"
        export FREECAD_MCP_TOKEN
      ''}
      exec ${mcpPackage}/bin/freecad-mcp "$@"
    '';
  };

  isIPv4 = value: builtins.match "([0-9]{1,3}\\.){3}[0-9]{1,3}(/[0-9]{1,2})?" value != null;
in
{
  options.purpose.diy.cad.freecad = {
    enable = mkEnableOption "FreeCAD addon and macro provisioning" // {
      default = config.purpose.diy.cad.enable;
      defaultText = "config.purpose.diy.cad.enable";
    };

    package = mkOption {
      type = package;
      default = pkgs.freecad;
      defaultText = "pkgs.freecad";
      description = "The FreeCAD package with the declared module paths applied.";
    };

    dataDir = mkOption {
      type = nullOr str;
      default = null;
      defaultText = "FreeCAD's versioned user data directory";
      description = "FreeCAD user data directory. Null derives it from the packaged FreeCAD version.";
    };

    nixModDir = mkOption {
      type = nullOr str;
      default = null;
      defaultText = "~/.local/share/freecad/nix-mod";
      description = "Writable directory for `copy` and `seed` addons. Null uses the default data path.";
    };

    addons = mkOption {
      type = attrsOf addonType;
      default = { };
      description = "Addons provisioned by Nix.";
    };

    macros = mkOption {
      type = attrsOf macroType;
      default = { };
      description = "Macro units provisioned by Nix.";
    };

    mcp = {
      enable = mkEnableOption "FreeCAD MCP addon and server";

      port = mkOption {
        type = port;
        default = 9875;
        readOnly = true;
        description = "RPC listener port. Upstream hardcodes this value.";
      };

      autoStart = mkOption {
        type = bool;
        default = true;
        description = "Start the RPC server when FreeCAD loads.";
      };

      restrictedMode = mkOption {
        type = bool;
        default = false;
        description = "Enable the upstream restricted mode.";
      };

      projectRoots = mkOption {
        type = listOf str;
        default = [ ];
        description = "Project roots passed through to the addon.";
      };

      authTokenSecret = mkOption {
        type = nullOr str;
        default = null;
        description = "sops secret holding `FREECAD_MCP_TOKEN`.";
      };

      remote = {
        enable = mkOption {
          type = bool;
          default = false;
          description = "Bind the RPC server to all interfaces.";
        };

        allowedIPs = mkOption {
          type = listOf str;
          default = [ "127.0.0.1" ];
          description = "App-level IPv4 addresses or CIDR ranges.";
        };

        openFirewall = mkOption {
          type = bool;
          default = true;
          description = "Open the RPC port through the NixOS helper when remote access is enabled.";
        };
      };
    };
  };

  config = mkIf cfg.enable {
    purpose.diy.cad.freecad.package = if cfg.enable then freecadPackage else pkgs.freecad;

    assertions = [
      {
        assertion = config.purpose.diy.cad.enable;
        message = "`purpose.diy.cad.freecad.enable` requires `purpose.diy.cad.enable`.";
      }
      {
        assertion = !cfg.mcp.enable || !cfg.mcp.remote.enable || cfg.mcp.authTokenSecret != null;
        message = "Remote FreeCAD MCP requires `authTokenSecret`; the RPC can execute arbitrary Python.";
      }
      {
        assertion = !cfg.mcp.remote.enable || cfg.mcp.remote.allowedIPs != [ ];
        message = "Remote FreeCAD MCP requires at least one allowed IP or CIDR.";
      }
      {
        assertion = all isIPv4 cfg.mcp.remote.allowedIPs;
        message = "FreeCAD MCP only supports IPv4 addresses and CIDR ranges in `allowedIPs`.";
      }
      {
        assertion = hasPrefix "${config.home.homeDirectory}/" "${macroDir}";
        message = "`dataDir` must be inside the home directory for macro file placement.";
      }
      {
        assertion = !cfg.mcp.enable || (addonEntries.freecad-mcp.enable or false);
        message = "`mcp.enable` requires the internal `freecad-mcp` addon entry.";
      }
    ]
    ++ mapAttrsToList (name: addon: {
      assertion = addon.package != null || addon.source != null;
      message = "Addon `${name}` needs either `package` or `source`.";
    }) enabledAddons;

    home.packages = [ cfg.package ] ++ optional cfg.mcp.enable mcpWrapper;

    home.file = listToAttrs (
      map (
        macro:
        nameValuePair (relativeMacroPath macro.file) {
          source = macro.source;
          force = true;
        }
      ) linkedMacroFiles
    );

    home.activation = mkMerge [
      (mkIf (writableAddons != [ ]) {
        freecad-addons = hm.dag.entryAfter [ "writeBoundary" ] ''
          run mkdir -p ${escapeShellArg nixModDir}
          ${concatMapStringsSep "\n" (
            addon:
            if addon.mode == "copy" then
              ''
                run rm -rf ${escapeShellArg addon.targetPath}
                run mkdir -p ${escapeShellArg addon.targetPath}
                run cp -a -- ${escapeShellArg "${addon.sourcePath}/."} ${escapeShellArg "${addon.targetPath}/"}
                run chmod -R u+w ${escapeShellArg addon.targetPath}
              ''
            else
              ''
                if [ ! -e ${escapeShellArg addon.targetPath} ]; then
                  run mkdir -p ${escapeShellArg addon.targetPath}
                  run cp -a -- ${escapeShellArg "${addon.sourcePath}/."} ${escapeShellArg "${addon.targetPath}/"}
                  run chmod -R u+w ${escapeShellArg addon.targetPath}
                fi
              ''
          ) writableAddons}
        '';
      })

      (mkIf (writableMacroFiles != [ ]) {
        freecad-macros = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run mkdir -p ${escapeShellArg macroDir}
          ${concatMapStringsSep "\n" (
            macro:
            if macro.mode == "copy" then
              ''
                run rm -f ${escapeShellArg "${macroDir}/${macro.file}"}
                run cp -f -- ${escapeShellArg macro.source} ${escapeShellArg "${macroDir}/${macro.file}"}
              ''
            else
              ''
                if [ ! -e ${escapeShellArg "${macroDir}/${macro.file}"} ]; then
                  run cp -f -- ${escapeShellArg macro.source} ${escapeShellArg "${macroDir}/${macro.file}"}
                fi
              ''
          ) writableMacroFiles}
        '';
      })
    ];

    sops.secrets = mkIf (cfg.mcp.enable && cfg.mcp.authTokenSecret != null) {
      ${cfg.mcp.authTokenSecret} = { };
    };

    sops.templates = mkIf cfg.mcp.enable {
      "freecad-mcp-settings" = {
        path = "${freecadDataDir}/freecad_mcp_settings.json";
        mode = "0600";
        content = builtins.toJSON {
          remote_enabled = cfg.mcp.remote.enable;
          allowed_ips = concatStringsSep ", " cfg.mcp.remote.allowedIPs;
          auto_start_rpc = cfg.mcp.autoStart;
          auth_token =
            if cfg.mcp.authTokenSecret == null then "" else config.sops.placeholder.${cfg.mcp.authTokenSecret};
          restricted_mode = cfg.mcp.restrictedMode;
          project_roots = cfg.mcp.projectRoots;
        };
      };
    };
  };
}
