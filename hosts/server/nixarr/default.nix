{
  inputs,
  config,
  lib,
  self,
  ...
}:
let
  clusterHost = self.data.network.cluster.hosts.${config.networking.hostName};
in
{
  imports = [
    inputs.nixarr.nixosModules.default
    ./arr
  ];

  users.users.jellyfin.extraGroups = [ "video" ];

  sops.secrets.wireguard = {
    format = "binary";
    sopsFile = ./wg.conf;
    restartUnits = [
      "wg.service"
      "wg-tunnel.service"
    ];
  };

  vpnNamespaces.wg.allowedIngress = lib.mkForce (
    self.data.network.cidrs
    ++ [
      self.data.network.cluster.cidr
      "127.0.0.1"
    ]
  );

  hardware.graphics = {
    enable = true;
  };

  nixarr = {
    enable = true;

    vpn = {
      enable = true;
      vpnTestService.enable = true;
      wgConf = config.sops.secrets.wireguard.path;
      proxyListenAddr = "[${clusterHost}]";
      proxyImpl = "socket-proxyd";
    };

    jellyfin.enable = true;
    seerr.enable = true;
  };

  services.jellyfin = {
    hardwareAcceleration = {
      enable = true;
      type = "vaapi";
      device = "/dev/dri/renderD128";
    };

    forceEncodingConfig = false;
    transcoding = {
      enableHardwareEncoding = true;
      maxConcurrentStreams = null;
      enableToneMapping = false; # Causes playback errors.
      throttleTranscoding = true;
      hardwareEncodingCodecs = {
        hevc = true;
        av1 = false;
      };
      hardwareDecodingCodecs = {
        av1 = true;
        h264 = true;
        hevc = true;
        vp9 = true;
      };
    };
  };

  systemd.services.jellyfin.preStart = lib.mkBefore ''
    cfg="${config.services.jellyfin.configDir}/network.xml"
    if [ -f "$cfg" ] && ! grep -qF '${clusterHost}' "$cfg"; then
      sed -i 's|<LocalNetworkAddresses>|<LocalNetworkAddresses>\n    <string>${clusterHost}</string>|' "$cfg"
    fi
  '';

  server = {
    dashboard.icon = "sh-mediamanager";

    proxy.virtualHosts = {
      jellyfin = {
        public = true;
        ports = [ config.nixarr.jellyfin.port ];
        extraConfig = ''
          reverse_proxy localhost:${toString config.nixarr.jellyfin.port}
        '';
      };
      seerr = {
        public = true;
        ports = [ config.nixarr.seerr.port ];
        extraConfig = ''
          reverse_proxy localhost:${toString config.nixarr.seerr.port}
        '';
      };
    };
  };
}
