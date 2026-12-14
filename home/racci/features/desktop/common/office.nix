{ pkgs, ... }:
let
  inherit (pkgs)
    gnome-calculator
    gnome-calendar
    gnome-clocks
    gnome-contacts
    libreoffice
    newsflash
    papers
    take-control-viewer
    wike
    ;
in
{
  home.packages = [
    libreoffice
    newsflash # RSS
    papers # PDF viewer
    gnome-calendar
    gnome-clocks
    gnome-calculator
    gnome-contacts

    take-control-viewer
  ];

  apps.onDemand.apps = [
    wike
  ];

  xdg.mimeApps.defaultApplications = {
    "application/pdf" = "org.gnome.Papers.desktop";
  };

  user.files.persistence = {
    directories = [
      ".config/libreoffice/4/user/config"
      ".config/news-flash"
      ".config/evolution"
      ".local/share/evolution"
      ".local/share/news-flash"
    ];
    files = [
      ".config/libreoffice/4/user/registrymodifications.xcu"
    ];
  };
}
