{
  self,
  pkgs,
  ...
}:
let
  devDebugCategories = [
    "Development"
    "Debugger"
  ];
in
{
  imports = [
    ./features/desktop/hyprland

    "${self}/home/shared/features/games"
    "${self}/home/shared/applications"
    "${self}/home/shared/features/windows.nix"
  ];

  user.files.persistence.enable = true;

  apps.onDemand.apps = [
    {
      package = pkgs.bustle;
      categories = devDebugCategories;
    }
    {
      package = pkgs.d-spy;
      categories = devDebugCategories;
    }
    {
      package = pkgs.door-knocker;
      categories = devDebugCategories;
    }
  ];

  wayland.windowManager.hyprland.settings = {
    monitor = [
      {
        output = "DP-6";
        mode = "3840x2160@240";
        position = "0x0";
        scale = 1;
        vrr = true;
        bitdepth = 10;
        supports_wide_color = true;
        supports_hdr = true;
        sdr_min_luminance = 0.005;
        sdr_max_luminance = 350;
      }
      {
        output = "DP-1";
        mode = "2560x1440@144";
        position = "-2560x360";
        scale = 1;
        vrr = true;
      }
      {
        output = "HDMI-A-1";
        mode = "2560x1440@120";
        position = "3840x360";
        scale = 1;
        vrr = false;
      }
    ];
  };

  core.audio = {
    disableFacterDevices = true;
    facterKeepDevices = [
      "152a:85dd" # SMSL SU8 USB2.0
      "1235:8218" # Focusrite Scarlett Solo 4th Gen
    ];

    profilePriorities = {
      "alsa_card.usb-SMSL_SMSL_SU8_USB2.0-00" = [ "pro-audio" ];
      "alsa_card.usb-Focusrite_Scarlett_Solo_4th_Gen_S1VXX1F360DBE3-00" = [ "pro-audio" ];
    };

    defaultSink = "alsa_output.usb-SMSL_SMSL_SU8_USB2.0-00.pro-output-0";
    defaultSource = "alsa_input.usb-Focusrite_Scarlett_Solo_4th_Gen_S1VXX1F360DBE3-00.pro-input-0";

    disabledDevices = [
      "~alsa_input.usb-C-Media_Electronics_Inc._USB_Advanced_Audio_Device-00.*" # Acasis Dock
      "~alsa_output.usb-C-Media_Electronics_Inc._USB_Advanced_Audio_Device-00.*" # Acasis Dock
    ];

    updateDevices = {
      "~alsa_output.usb-SMSL_SMSL_SU8_USB2.0-00.*" = {
        "session.suspend-timeout-seconds" = 0;
      };
    };
  };

  programs.ssh.settings = {
    "windows-work" = {
      HostName = "192.168.122.79";
      User = "AzureAD\\james@amt.com.au";
      IdentitiesOnly = true;
    };
  };

  purpose = {
    enable = true;

    development = {
      enable = true;

      languages = {
        nix.enable = true;
        rust.enable = true;
        csharp.enable = true;
        powershell.enable = true;
      };

      tools = {
        docker.enable = true;
      };

      editors = {
        ai.enable = true;
        # ai.tabby.enable = true;
        vscode.enable = false;
        helix.enable = true;
      };

      vcs.enableJJDescWrapper = true;
    };

    gaming = {
      enable = true;
      osu.enable = true;
      steam.enable = true;
      vr.enable = true;
      minecraft.enable = true;

      modding = {
        enable = true;
        enableSatisfactory = true;
        enableBeatSaber = true;
        enableThunderstore = true;
      };

      simulator = {
        enable = true;
        enableRacing = true;
      };
    };

    modelling = {
      enable = true;
      blender.enable = false;
    };

    diy = {
      enable = true;
      printing = {
        enable = true;
        gitSync = {
          enable = true;
          remoteUrl = "https://github.com/DaRacci/.orca-slicer.git";
        };
      };

      cad = {
        enable = true;

        freecad = {
          enable = true;

          addons = {
            fasteners = { };

            freezerecompute = {
              source = "${self.inputs.freecad-freezerecompute}/addon";
              target = "FreezeRecompute";
              mode = "link";
            };
          };

          macros = {
            threadcut.files = {
              "ThreadCut.FCMacro" = "${self}/modules/home-manager/purpose/diy/freecad/macros/ThreadCut.FCMacro";
              "ThreadCut.py" = "${self}/modules/home-manager/purpose/diy/freecad/macros/ThreadCut.py";
            };

            ventfeature.files = {
              "VentFeature.FCMacro" =
                "${self}/modules/home-manager/purpose/diy/freecad/macros/VentFeature.FCMacro";
              "VentFeature.py" = "${self}/modules/home-manager/purpose/diy/freecad/macros/VentFeature.py";
            };
          };

          mcp = {
            enable = true;
            authTokenSecret = "FREECAD_MCP_TOKEN";

            remote = {
              enable = true;
              allowedIPs = [
                "127.0.0.1"
                "192.168.2.0/24"
                "100.64.0.0/10"
              ];
              openFirewall = true;
            };
          };
        };
      };
    };
  };

  programs.looking-glass-client = {
    enable = true;
    settings = {
      input = {
        captureOnFocus = false;
        autoCapture = false;
        escapeKey = "KEY_END";
      };

      win = {
        fullScreen = true;
      };
    };
  };
}
