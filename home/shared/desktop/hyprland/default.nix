{
  self,
  osConfig ? null,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    "${self}/home/shared/desktop/common"
    "${self}/home/shared/desktop/wayland"

    ./nvidia.nix
  ];

  wayland.windowManager.hyprland = rec {
    enable = true;
    package = if (osConfig != null) then osConfig.programs.hyprland.package else pkgs.hyprland;
    portalPackage = pkgs.xdg-desktop-portal-hyprland;

    xwayland.enable = true;
    systemd.enable = false;

    custom-settings.permission.screenCopy = [
      "${portalPackage}/libexec/.xdg-desktop-portal-hyprland-wrapped"
    ];
  };

  xdg.portal = {
    enable = true;
    xdgOpenUsePortal = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];

    config = {
      Hyprland = {
        default = [
          "hyprland"
          "gtk"
        ];

        "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
      };
    };
  };

  home.activation.refresh-xdg-desktop-portal-gtk = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe pkgs.xdg-portal-gtk-refresh}
  '';
}
