{
  services = {
    wyoming = {
      piper.servers.default = {
        enable = true;
        uri = "tcp://[::]:10200";
        voice = "en_GB-cori-high";
        # Upstream advertises the bind host through inet_aton, which rejects IPv6.
        # The cluster network is IPv6-only, so clients reach the server through the proxy.
        zeroconf.enable = false;
      };
      faster-whisper.servers.default = {
        enable = true;
        uri = "tcp://[::]:10300";
        device = "auto";
        language = "auto";
        model = "distil-small.en";
        # Upstream advertises the bind host through inet_aton, which rejects IPv6.
        # The cluster network is IPv6-only, so clients reach the server through the proxy.
        zeroconf.enable = false;
      };
    };
  };
  server = {
    dashboard.items = {
      piper.icon = "sh-piper-tts";
      whisper.icon = "sh-openai";
    };

    proxy.virtualHosts = {
      whisper = rec {
        ports = [ l4.listenPort ];
        l4 = {
          listenPort = 10300;
          protocol = "tcp";
          config = ''
            route {
              proxy localhost:${toString l4.listenPort}
            }
          '';
        };
      };

      piper = rec {
        ports = [ l4.listenPort ];
        l4 = {
          listenPort = 10200;
          protocol = "tcp";
          config = ''
            route {
              proxy localhost:${toString l4.listenPort}
            }
          '';
        };
      };
    };
  };
}
