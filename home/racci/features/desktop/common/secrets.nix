{
  config,
  osConfig ? null,
  pkgs,
  ...
}:
let
  inherit (pkgs)
    _1password-cli
    bitwarden-cli
    bitwarden-desktop
    ;

  systemGui = osConfig != null && (osConfig.programs._1password-gui.enable or false);
  onepasswordGui =
    if systemGui then osConfig.programs._1password-gui.package else pkgs._1password-gui;
in
{
  home.packages = [
    _1password-cli
    bitwarden-desktop
    bitwarden-cli
  ]
  ++ (if systemGui then [ ] else [ onepasswordGui ]);

  user.files.persistence = {
    files = [ ".config/1Password/1password.sqlite" ];
    directories = [
      ".config/1Password/settings"
      ".config/Bitwarden"
      ".gnupg"
    ];
  };

  home.sessionVariables = {
    "SSH_AUTH_SOCK" = "${config.home.homeDirectory}/.1password/agent.sock";
  };

  user.autorun.services = {
    "1password" = {
      package = onepasswordGui;
      extraArgs = [ "--silent" ];
    };
  };

  # https://developer.1password.com/docs/ssh/agent/config
  xdg.configFile."1Password/ssh/agent.toml".source = pkgs.writers.writeTOML "agent.toml" {
    ssh-keys = [
      { vault = "Hosts & Users"; }
      { vault = "Employee"; }
    ];
  };

  wayland.windowManager.hyprland.custom-settings.lua.luaModules = [ ./lua/secrets.lua ];

  programs.git.settings.gpg.ssh.program = "${onepasswordGui}/bin/op-ssh-sign";
  programs.gpg.enable = true;
  services.gpg-agent = {
    enable = true;
    pinentry.package = pkgs.pinentry-tty;
  };

  core.uwsm.sliceAllocation.background = [ "gpg-agent" ];
}
