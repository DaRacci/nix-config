{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    getExe
    getExe'
    toShellVars
    ;

  cfg = config.services.ai-agent;
in
{
  sops = {
    secrets = {
      "AI_AGENT/OPENROUTER_API_KEY" = { };
      "AI_AGENT/OPENCODE_GO_API_KEY" = { };
      "AI_AGENT/DISCORD_BOT_TOKEN" = { };
      "AI_AGENT/API_SERVER_TOKEN" = { };
    };

    templates."HERMES_ENV".content = toShellVars {
      OPENROUTER_API_KEY = config.sops.placeholder."AI_AGENT/OPENROUTER_API_KEY";
      OPENCODE_GO_API_KEY = config.sops.placeholder."AI_AGENT/OPENCODE_GO_API_KEY";
      SEARXNG_URL = "https://search.racci.dev";

      N8N_BASE_URL = "https://n8n.racci.dev";
    };
  };

  server.proxy.virtualHosts.agent = {
    public = true;

    ports = [
      cfg.dashboard.port
      cfg.platform.apiServer.port
      cfg.platform.webhook.port
    ];

    extraConfig = ''
      redir /v1 /v1/
      redir /webhook /webhook/

      @apiRequest {
        path /v1*
        method POST
        header Authorization *
        client_ip private_ranges
      }

      handle @apiRequest {
        reverse_proxy localhost:${toString cfg.platform.apiServer.port}
      }

      @webhookRequest {
        path /webhook*
        method POST
      }

      handle @webhookRequest {
          reverse_proxy localhost:${toString cfg.platform.webhook.port}
      }

      @profileWebhookRequest {
        path /p/*/webhooks/*
        method POST
      }

      handle @profileWebhookRequest {
          reverse_proxy localhost:${toString cfg.platform.webhook.port}
      }

      @remainingWebhookOrApiRequest {
        path /webhook*
        path /p/*/webhooks*
        path /v1*
      }

      handle @remainingWebhookOrApiRequest {
        respond "Unauthorized" 401
      }

      handle {
        reverse_proxy localhost:${toString cfg.dashboard.port}
      }
    '';
  };

  ai.models.primary = [
    {
      provider = "opencode-go";
      model = "deepseek-v4.1-flash";
      priority = 0;
    }
    {
      provider = "openrouter";
      model = "~deepseek/deepseek-flash-latest";
      priority = 1;
    }
  ];

  services = {
    ai-agent = {
      enable = true;
      memory.enable = true;

      dashboard = {
        enable = true;
        publicURL = "https://agent.racci.dev";

        oidc = {
          enable = true;
          provider = "self-hosted";
          issuer = "https://auth.racci.dev/oauth2/openid/hermes";
          clientId = "hermes";
        };
      };

      voice = {
        enable = true;
        wyoming-stt.enable = true;
      };

      extras = {
        scraper = {
          enable = true;
          searxEndpoint = "https://search.racci.dev";
        };
      };

      platform = {
        apiServer = {
          enable = true;
          host = "::";
        };

        discord = {
          enable = true;
          tokenReference = "AI_AGENT/DISCORD_BOT_TOKEN";
          homeChannel = "634580724158038027";
          allowedUsers = [ "613898815447105547" ];
        };

        hassio = {
          enable = true;
          url = "https://hassio.racci.dev";
        };

        webhook.enable = true;
      };

      plugins = {
        agentiker-code-intel.enable = true;
        curator-evolver.enable = true;
        hermes-mobile-app-connector.enable = true;
        lightpanda.enable = true;
        openspec.enable = true;
        rtk-rewrite.enable = true;
      };

      profileSync = {
        enable = true;
        interval = "3h";

        defaults = {
          env = { };

          settings = { };

          lock = {
            env = [ ];
            settings = [
              "sessions.auto_archive"
              "web.search_backend"
              "web.extract_backend"
            ];
          };
        };

        links = {
          default =
            let
              mkHomeLink = target: {
                inherit target;
                source = "/home/hermes/${target}";
              };
            in
            [
              {
                target = "scripts";
                source = "/data/srv/scripts";
                root = "profile";
              }
            ]
            ++ (
              [
                ".gitconfig"
                ".config/git"
                ".config/nix"
                ".config/jj/config.toml"
                ".config/gh"
                ".config/tea"
                ".cargo"
                ".rustup"
                ".cache/uv"
                ".cache/pip"
                ".cache/nix"
                ".local/share/uv/python"
                ".cache/ms-playwright"
                ".npm"
                ".npm-prefix"
                ".local/bin"
              ]
              |> map mkHomeLink
            );
        };
      };

      nixGcroot.enable = true;

      homeFiles = {
        ".config/nix/nix.conf" = {
          content = ''
            experimental-features = nix-command flakes pipe-operator
            store = daemon
          '';
        };

        ".local/bin/nix" = {
          mode = "0755";
          content = ''
            #!/bin/sh
            set -e

            requests=/data/.hermes/state/gcroots/requests
            real_nix=${getExe pkgs.nix}

            outlinks=""
            prev=""
            for arg in "$@"; do
              if [ "$prev" = "--out-link" ] || [ "$prev" = "-o" ]; then
                outlinks="$outlinks$arg
            "
                prev=""
                continue
              fi
              case "$arg" in
                --out-link=*)
                  outlinks="$outlinks''${arg#--out-link=}
            "
                  ;;
                --out-link|-o) prev="$arg" ;;
                *) prev="" ;;
              esac
            done

            status=0
            "$real_nix" "$@" || status=$?

            if [ "$status" -eq 0 ] && [ -n "$outlinks" ]; then
              mkdir -p "$requests" 2>/dev/null || true
              printf '%s\n' "$outlinks" | while IFS= read -r link; do
                [ -n "$link" ] || continue
                case "$link" in
                  /*) abs="$link" ;;
                  *) abs="$PWD/$link" ;;
                esac
                case "$abs" in
                  */.direnv/*) ;;
                  *) continue ;;
                esac
                [ -L "$abs" ] || continue
                tmp=$(mktemp "$requests/.req.XXXXXX" 2>/dev/null) || continue
                printf '%s\n' "$abs" > "$tmp"
                mv -f "$tmp" "$requests/req-$$-$(date +%s%N)" 2>/dev/null || {
                  rm -f "$tmp"
                  continue
                }
              done
            fi

            exit "$status"
          '';
        };
      };
    };

    hermes-agent = {
      settings = {
        timezone = config.time.timeZone;
        display.pet = {
          enabled = false;
          slug = "megumin";
        };
      };
      container.extraVolumes = [ "/nix/var/nix/daemon-socket:/nix/var/nix/daemon-socket" ];
      environmentFiles = [ config.sops.templates."HERMES_ENV".path ];
      environment = {
        MNEMOSYNE_SYNC_REMOTE = "http://127.0.0.1:8765";
        MNEMOSYNE_SYNC_KEY_FILE = "file:${config.sops.secrets.MNEMOSYNE_SYNC_KEY.path}";
      };
    };
  };

  services.ai-agent.containerPostStart = [
    {
      command = "${getExe pkgs.docker} cp /etc/ssh/authorized_keys.d/root hermes-agent:/home/hermes/.ssh/authorized_keys";
      host = true;
    }
    ''
      # Privilege separation
      getent passwd sshd >/dev/null 2>&1 || useradd -r -s /sbin/nologin -d /var/empty -M sshd
      mkdir -p /var/empty && chmod 755 /var/empty
      mkdir -p /etc/ssh

      ${getExe' pkgs.openssh "ssh-keygen"} -A

      cat > /etc/ssh/sshd_config_hermes <<'SSHDCFG'
      Port 2222
      ListenAddress 0.0.0.0
      HostKey /etc/ssh/ssh_host_ed25519_key
      HostKey /etc/ssh/ssh_host_rsa_key
      HostKey /etc/ssh/ssh_host_ecdsa_key
      PubkeyAuthentication yes
      AuthorizedKeysFile .ssh/authorized_keys
      PasswordAuthentication no
      ChallengeResponseAuthentication no
      UsePAM no
      X11Forwarding no
      PrintMotd no
      ClientAliveInterval 60
      ClientAliveCountMax 3
      LogLevel VERBOSE
      SSHDCFG

      passwd -d hermes 2>/dev/null || true

      touch /etc/ssh/.provisioned
    ''

    ''
      touch /home/hermes/.profile
      grep -q '^export HERMES_HOME=' /home/hermes/.profile \
        || echo 'export HERMES_HOME=/data/.hermes' >> /home/hermes/.profile
    ''

    ''
      pkill -f "sshd.*-f /etc/ssh/sshd_config_hermes" 2>/dev/null || true
      sleep 1
      ${getExe' pkgs.openssh "sshd"} -f /etc/ssh/sshd_config_hermes -E /tmp/sshd-container.log
    ''

    # Hermes requires a more up to date version than the ubuntu image provides.
    ''
      ln -sfn ${getExe pkgs.gh} /usr/local/bin/gh
    ''
  ];

  server.network.openPortsForSources.lan.tcp = [ 2222 ];
}
