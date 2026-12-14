{ pkgs, ... }:
let
  inherit (pkgs)
    discord
    nextcloud-talk-desktop
    polari
    tuba
    ;
in
{
  home.packages = [ discord ];

  apps.onDemand.apps = [
    polari
    tuba
    nextcloud-talk-desktop
  ];

  user.files.persistence.directories = [
    ".config/Vencord/settings"
    ".config/Nextcloud Talk"
    ".config/discord"
    ".local/share/polari"
  ];
}
