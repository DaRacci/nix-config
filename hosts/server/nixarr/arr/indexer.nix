{
  config,
  ...
}:
{
  nixarr.prowlarr = {
    enable = true;
    vpn.enable = true;
  };

  systemd.services.prowlarr = {
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "10s";
      StartLimitIntervalSec = 90;
      StartLimitBurst = 3;
    };
  };

  server.proxy.virtualHosts.prowlarr = {
    ports = [ config.nixarr.prowlarr.port ];
    extraConfig = ''
      reverse_proxy localhost:${toString config.nixarr.prowlarr.port}
    '';
  };
}
