{
  pkgs,
  ...
}:
{
  programs.vicinae = {
    enable = true;
    package = pkgs.vicinae.override { withLocalAI = false; };
    systemd.enable = true;
    settings = {
      telemetry.system_info = false;
      encrypt_sensitive_data = true;
      developer.enabled = false;
      theme.enabled = false;
      power.enabled = false;

      providers = {
        scripts.preferences.customDirs = [ "/home/racci/.local/bin" ];

        core.entrypoints = {
          about.enabled = false;
          documentation.enabled = false;
          manage-fallback.enabled = false;
          open-config-file.enabled = false;
          open-default-config.enabled = false;
          report-bug.enabled = false;
          sponsor.enabled = false;
        };

        browser-extension.entrypoints = {
          shortcut-active-tab.enabled = false;
        };

        system.entrypoints = {
          browse-apps.enabled = false;
          toggle-mute.enabled = false;
          volume-0.enabled = false;
          volume-25.enabled = false;
          volume-50.enabled = false;
          volume-75.enabled = false;
          volume-100.enabled = false;
          volume-up.enabled = false;
          volume-down.enabled = false;
        };

        clipboard = {
          preferences = {
            encryption = true;
            ignorePasswords = false;
          };
          entrypoints = {
            clear.enabled = false;
            clear-history.enabled = false;
          };
        };

        files.preferences = {
          autoIndexing = true;
          indexingPaths = [
            "/home/racci/Templates"
            "/home/racci/Pictures"
            "/home/racci/Documents"
            "/home/racci/Downloads"
            "/home/racci/Videos"
            "/home/racci/Projects"
            "/home/racci/Music"
          ];
          excludedIndexingPaths = [
            "/home/racci/Projects/Coding"
            "/home/racci/Projects/AIFS"
          ];
        };

        "@Ninetonine/store.vicinae.searxng" = {
          preferences = {
            instance_domain = "https://search.racci.dev";
            languages = "en";
          };
        };

        "@knoopx/store.vicinae.nix".entrypoints = {
          flake-packages.alias = "nf";
          home-manager-options.alias = "hmo";
          options.alias = "no";
          packages.alias = "np";
          pull-requests.alias = "npr";
          protondb-search.alias = "pdb";
        };

        "@xwaleedahmad/store.vicinae.kde-connect".entrypoints = {
          send-clipboard.enabled = false;
        };
      };
    };
  };

  wayland.windowManager.hyprland.custom-settings.lua.luaModules = [ ../lua/vicinae.lua ];

  # `.config/vicinae/settings.json` is managed by Home Manager.
  # Persisting the directory restores stale symlinks and backup files on boot,
  # which makes Home Manager activation fail before WirePlumber loads its rules.
  user.files.persistence.directories = [
    ".local/share/vicinae"
  ];
}
