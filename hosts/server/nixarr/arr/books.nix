{
  config,
  lib,
  ...
}:
{
  nixarr.shelfmark = {
    enable = true;
    vpn.enable = true;
  };

  server.proxy.virtualHosts.readarr = {
    ports = [ config.nixarr.shelfmark.port ];
    extraConfig = ''
      reverse_proxy localhost:${toString config.nixarr.shelfmark.port}
    '';
  };

  # The netns DNAT moves cluster traffic to the namespace veth address, so
  # the web UI has to listen on IPv6 as well.
  # Shelfmark builds "-b host:port", so the host has to be bracketed.
  services.shelfmark.environment.FLASK_HOST = lib.mkForce "[::]";
}
