{
  self,
  config,
  inputs,
  pkgs,
  ...
}:
let
  inherit (pkgs)
    alsa-lib
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    cups
    curl
    dbus
    expat
    fontconfig
    freetype
    fuse3
    gdk-pixbuf
    glib
    gtk3
    gtk4
    icu
    libGL
    libappindicator-gtk3
    libdrm
    libglvnd
    libnotify
    libpulseaudio
    libunwind
    libusb1
    libuuid
    libxkbcommon
    libxml2
    nspr
    nss
    openssl
    pango
    pipewire
    stdenv
    systemd
    vulkan-loader
    zlib
    ;
in
{
  imports = [
    inputs.jovian.nixosModules.default

    ./hardware.nix

    "${self}/hosts/desktop/shared/sessions/hyprland.nix"
  ];

  core = {
    containers.enable = true;
    virtualisation.enable = true;
    gaming.enable = true;
    networking.tailscale.enable = true;
    hm-helper._1password = {
      enableGUI = true;
      polkitPolicyOwners = [ "racci" ];
    };

    remote = {
      enable = true;
      streaming.enable = true;
    };
  };

  stylix.targets.kmscon.enable = false;

  services = {
    hardware.bolt.enable = true;
    metrics = {
      enable = true;
      upgradeStatus.enable = true;
      hacompanion = {
        enable = true;
        sensor = {
          webcam.enable = true;
          cpu_temp.enable = true;
          cpu_usage.enable = true;
          uptime.enable = true;
          memory.enable = true;
        };
      };
    };
  };

  boot = {
    quiet.enable = true;
    secure.enable = true;
    systemd.enable = true;
  };

  jovian = {
    steamos = {
      useSteamOSConfig = true;
      enableDefaultCmdlineConfig = false;
    };

    steam = {
      enable = true;
      updater.splash = "steamos";
      user = "racci";
    };

    decky-loader = {
      enable = true;
    };
  };

  programs = {
    nix-ld.enable = true;
    nix-ld.libraries = [
      alsa-lib
      at-spi2-atk
      at-spi2-core
      atk
      cairo
      cups
      curl
      dbus
      expat
      fontconfig
      freetype
      fuse3
      gdk-pixbuf
      glib
      gtk3
      gtk4
      icu
      libGL
      libappindicator-gtk3
      libdrm
      libglvnd
      libnotify
      libpulseaudio
      libunwind
      libusb1
      libuuid
      libxkbcommon
      libxml2
      config.hardware.graphics.package
      config.hardware.graphics.package32
      nspr
      nss
      openssl
      pango
      pipewire
      stdenv.cc.cc
      systemd
      vulkan-loader
      zlib
    ];
  };

  host = {
    persistence = {
      enable = true;
      directories = [
        {
          directory = "/var/lib/decky-loader";
          backup = "none";
        }
        #FIXME: This should ideally be removed and instead replaced by explicit directories per service.
        {
          directory = "/var/lib/private";
          mode = "0700";
          backup = "standard";
        }
      ];
    };
  };

  networking = {
    extraHosts = "192.168.2.210 pve.racci.dev";

    firewall = {
      allowedUDPPorts = [
        7860
        11434
        27031
        27036
      ];
      allowedTCPPorts = [
        9999
        22
        5990
        9943
        8080
        7860
        11434
        27036
        27037
        10400
        10401
      ];
    };

    nat = {
      enable = true;
      internalInterfaces = [ "ve-*" ];
      externalInterface = "eth0";
      enableIPv6 = true;
    };

    interfaces."eth0".wakeOnLan = {
      enable = true;
      policy = [
        "magic"
        "phy"
      ];
    };
  };

  services = {
    ollama = {
      enable = true;
      openFirewall = true;
      host = "0.0.0.0";
      package = pkgs.ollama;
      environmentVariables = {
        OLLAMA_ORIGINS = "http://192.168.0.0:*,app://obsidian.md:*";
        OLLAMA_KV_CACHE_TYPE = "q8_0";
        OLLAMA_FLASH_ATTENTION = "1";
        OLLAMA_NEW_ENGINE = "1";
        OLLAMA_NO_CLOUD = "1";
      };
    };
  };

  virtual-machines = {
    enable = true;
    guests = {
      gaming = {
        os = {
          type = "windows";
        };

        cpu = {
          threads = 12;
        };

        memory = {
          sharedMemory = true;
          reservedMemory = 60;
          maxMemory = 16 * 1024 * 1024 * 1024;
        };

        storage = { };

        graphics = {
          enable = true;
          method = "passthrough";
        };

        audio = true;
      };
    };
  };
}
