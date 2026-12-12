{
  config,
  lib,
  self,
  ...
}:
{
  nixarr = {
    transmission = {
      enable = true;
      vpn.enable = true;
      flood.enable = true;
      peerPort = 51413;

      privateTrackers.cross-seed = {
        enable = true;
        indexIds = [
          2
          5
          7
          10
          11
          12
          15
          17
          22
          24
          27
          29
        ];

        extraSettings = {
          excludeRecentSearch = "90 days";
          excludeOlder = "270 days";
        };
      };

      extraSettings = {
        rpc-host-whitelist-enabled = true;
        rpc-host-whitelist = "transmission.racci.dev";

        upload_limit = 4096;
        upload_limit_enabled = true;

        ratio_limit = 2;
        ratio_limit_enabled = true;
      };
    };

    sabnzbd = {
      enable = true;
      vpn.enable = true;
      whitelistRanges = self.data.network.ipv4Cidrs ++ [ self.data.network.cluster.cidr ];
      whitelistHostnames = [ "sabnzbd.racci.dev" ];
    };
  };

  services = {
    transmission.openPeerPorts = lib.mkForce true;
    sabnzbd.allowConfigWrite = true;
    sabnzbd.configFile = null;

    # local_ranges and the X-Forwarded-For check both reject the cluster peer.
    # Exposure 4 allows the web UI behind the authenticated proxy.
    sabnzbd.settings.misc.inet_exposure = lib.mkForce 4;
  };

  systemd.services.transmission = {
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "10s";
      StartLimitIntervalSec = 90;
      StartLimitBurst = 3;
    };
  };

  server.proxy.virtualHosts = {
    transmission = {
      ports = [ config.nixarr.transmission.uiPort ];
      extraConfig = ''
        reverse_proxy localhost:${toString config.nixarr.transmission.uiPort}
      '';
    };
    sabnzbd = {
      ports = [ config.nixarr.sabnzbd.guiPort ];
      extraConfig = ''
        reverse_proxy localhost:${toString config.nixarr.sabnzbd.guiPort}
      '';
    };
  };
}
