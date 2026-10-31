{ inputs, ... }:
{
  imports = [ inputs.treefmt.flakeModule ];

  perSystem = _: {
    treefmt = {
      projectRootFile = ".git/config";

      programs = {
        actionlint.enable = true;
        deadnix.enable = true;
        nixfmt.enable = true;
        shellcheck.enable = true;
        statix = {
          enable = true;
          # TODO:https://github.com/oppiliappan/statix/pull/152
          disabled-lints = [ "manual_inherit_from" ];
        };
        mdformat = {
          enable = true;
          plugins = ps: [ ps.mdformat-front-matters ];
        };
        mdsh.enable = true;
        keep-sorted.enable = true;
        ruff-check.enable = true;
        ruff-format.enable = true;
        prettier.enable = true;
        biome = {
          enable = true;
          settings.formatter = {
            indentStyle = "space";
            indentWidth = 2;
            lineWidth = 80;
          };
          includes = [
            "*.css"
            "*.js"
            "*.json"
          ];
        };
      };

      settings = {
        formatter = {
          shellcheck.excludes = [ ".envrc" ];
          prettier.includes = inputs.nixpkgs.lib.mkForce [ "*.{yaml,yml}" ];
        };
        excludes = [
          ".agents/**"
          "openspec/**"
          "**/secrets.yaml"
          "**/ssh_host_ed25519_key.pub"
          "hosts/server/nixauth/provisioning.json"
          "hosts/server/nixdb/redis-mappings.json"
          # "modules/home-manager/purpose/diy/freecad/macros/**"
          "hosts/server/nixio/tunnel/credentials.json"
        ];
      };
    };
  };
}
