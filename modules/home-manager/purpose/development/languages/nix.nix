{
  inputs,
  config,
  pkgs,
  lib,
  importExternals ? true,
  ...
}:
let
  inherit (lib) getExe optional;

  flakePrelude = ''
    let
      root = toString ./.;
      hasFlake = builtins.pathExists (root + "/flake.nix");
      f = if hasFlake then builtins.getFlake root else null;
      hostFile = if builtins.pathExists /etc/hostname then builtins.replaceStrings ["\n"] [""] (builtins.readFile /etc/hostname) else "";
      nixosNames = if f == null then [] else builtins.attrNames (f.nixosConfigurations or {});
      host = if builtins.elem hostFile nixosNames then hostFile else if nixosNames != [] then builtins.head nixosNames else null;
      homeNames = if f == null then [] else builtins.attrNames (f.homeConfigurations or {});
      homeName = if homeNames != [] then builtins.head homeNames else null;
    in
  '';
in
import ./mkLanguage.nix rec {
  inherit
    config
    pkgs
    lib
    ;

  name = "nix";

  lsp = [
    {
      name = "nixd";
      package = pkgs.nixd;
      filetypes = [ ".nix" ];
      editors.opencode.command = [
        "nixd"
        "--semantic-tokens"
        "--inlay-hints"
      ];
      settings = {
        nixpkgs.expr = flakePrelude + ''
          if hasFlake && (f.inputs ? nixpkgs) then
            import f.inputs.nixpkgs { }
          else
            import <nixpkgs> { }
        '';
        options = {
          nixos.expr = flakePrelude + ''
            if host != null
              && (f ? nixosConfigurations)
              && (f.nixosConfigurations ? ''${host})
              && (f.nixosConfigurations.''${host} ? options) then
                f.nixosConfigurations.''${host}.options
              else
                { }
          '';
          home-manager.expr = flakePrelude + ''
            if host != null
              && (f ? nixosConfigurations)
              && (f.nixosConfigurations ? ''${host})
              && (f.nixosConfigurations.''${host} ? options)
              && (f.nixosConfigurations.''${host}.options ? home-manager) then
                f.nixosConfigurations.''${host}.options.home-manager.users.type.getSubOptions []
              else
                { }
          '';
          standalone-home.expr = flakePrelude + ''
            if homeName != null
              && (f ? homeConfigurations)
              && (f.homeConfigurations ? ''${homeName})
              && (f.homeConfigurations.''${homeName} ? options) then
                f.homeConfigurations.''${homeName}.options
              else
                { }
          '';
          flake-parts.expr = flakePrelude + ''
            let
              debugOptions = if (f ? debug) && (f.debug ? options) then f.debug.options else { };
              currentOptions = if (f ? currentSystem) && (f.currentSystem ? options) then f.currentSystem.options else { };
            in
            debugOptions // currentOptions
          '';
        };
      };
    }
    {
      name = "nil";
      package = pkgs.nil;
      filetypes = [ ".nix" ];

      # nil has no built-in formatter, it shells out to this command.
      # nixd formats too but stays unflagged, so nil owns the formatter slot.
      initializationOptions.formatting.command = [ "nixfmt" ];
      providesFormatting = true;
    }
  ];

  formatters = [
    {
      name = "nixfmt";
      package = pkgs.nixfmt;
      filetypes = [ ".nix" ];
    }
  ];

  editors = {
    zed.extensions = [ "nix" ];

    vscode = {
      profile = "default";
      extensions = [ "jnoortheen.nix-ide" ];
      settings = {
        "nix.enableLanguageServer" = true;
        "nix.serverPath" = getExe pkgs.nil;
        "nix.serverSettings" = {
          nil = {
            diagnostics = {
              ignored = [ ];
            };
            formatting = {
              command = [ (getExe pkgs.nixfmt) ];
            };
          };

          nixd = {
            formatting.command = getExe pkgs.nixfmt;
            eval = {
              enable = true;
              targets = {
                args = [
                  "-f"
                  "default.nix"
                ];
                installable = "";
              };
            };
            options = {
              enable = true;
              targets = {
                args = [
                  "-f"
                  "default.nix"
                ];
                installable = "";
              };
            };
          };
        };
      };
    };
  };

  extraPackages = [
    pkgs.dix
    pkgs.nix-init
    pkgs.nixpkgs-review
  ];

  imports = optional importExternals inputs.nix-index-database.homeModules.default;

  extraConfig = {
    programs.nix-index.enable = true;

    home.packages = extraPackages;

    xdg.configFile."nix-init/config.toml".source = pkgs.writers.writeTOML "config.toml" {
      maintainers = [ config.purpose.development.vcs.user.name ];
      nixpkgs = ''builtins.getFlake "nixpkgs"'';
    };
  };
}
