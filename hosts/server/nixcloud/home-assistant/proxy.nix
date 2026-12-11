{
  lib,
  pkgs,
  self,
  ...
}:
let
  httpConfig = {
    server_port = 8123;
    use_x_forwarded_for = true;
    trusted_proxies = [
      "127.0.0.1"
      "::1"
    ]
    ++ (
      self.data.network.subnets
      |> map (subnet: [
        subnet.ipv4.cidr
        subnet.ipv6.cidr
      ])
      |> lib.flatten
      |> lib.filterEmpty
    )
    ++ [
      self.data.network.cluster.cidr
      self.data.network.cluster.hosts.nixio
    ];
  };

  # HA 2026.11 keeps HTTP config in .storage/http (stable/pending) and treats
  # the configuration.yaml http: block as a one-time seed. Seed the stable slot
  # from httpConfig on every start so Nix stays authoritative and the startup
  # pending trial/auto-revert never runs.
  httpStore = pkgs.writeText "home-assistant-http-store.json" (
    builtins.toJSON {
      version = 3;
      minor_version = 1;
      key = "http";
      data = {
        stable = httpConfig // {
          cors_allowed_origins = [ "https://cast.home-assistant.io" ];
          login_attempts_threshold = -1;
          ip_ban_enabled = true;
          ssl_profile = "intermediate_v6";
          use_x_frame_options = true;
        };
        pending = null;
        yaml_migration_done = true;
      };
    }
  );
in
{
  server.proxy.virtualHosts = {
    hassio = {
      public = true;
      ports = [ 8123 ];
      extraConfig = ''
        import cors https://ai.racci.dev # Required for MCP integration

        reverse_proxy http://localhost:${toString httpConfig.server_port}
      '';
    };
  };

  systemd.services.home-assistant.preStart = ''
    install -d -m 700 -o hass -g hass /var/lib/hass/.storage
    install -m 600 -o hass -g hass ${httpStore} /var/lib/hass/.storage/http
  '';
}
