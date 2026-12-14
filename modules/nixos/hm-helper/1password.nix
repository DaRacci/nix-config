{
  anyoneHasPackage,
  usersWithPackage,
  ...
}:
{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    literalExpression
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    ;

  cfg = config.core.hm-helper;
  opCfg = cfg._1password;
in
{
  options.core.hm-helper._1password = {
    enableGUI = mkEnableOption "Enable 1Password GUI support" // {
      default = anyoneHasPackage pkgs._1password-gui;
      defaultText = literalExpression "anyoneHasPackage pkgs._1password-gui";
    };

    polkitPolicyOwners = mkOption {
      type = lib.types.listOf lib.types.str;
      default = usersWithPackage pkgs._1password-gui;
      defaultText = literalExpression "usersWithPackage pkgs._1password-gui";
      description = "Users allowed to use 1Password polkit integration.";
    };

    enableCli = mkEnableOption "Enable 1Password Cli support" // {
      default = anyoneHasPackage pkgs._1password-cli;
      defaultText = literalExpression "anyoneHasPackage pkgs._1password-cli";
    };
  };

  config = mkIf cfg.enable (mkMerge [
    (mkIf opCfg.enableCli {
      programs._1password.enable = true;
    })

    (mkIf opCfg.enableGUI {
      programs._1password-gui = {
        enable = true;
        polkitPolicyOwners = opCfg.polkitPolicyOwners;
      };
    })
  ]);
}
