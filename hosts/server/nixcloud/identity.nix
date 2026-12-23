{
  config,
  pkgs,
  lib,
  self,
  ...
}:
let
  inherit (lib)
    flatten
    filterEmpty
    nameValuePair
    mapAttrs'
    toUpper
    ;
in
{
  sops.secrets =
    let
      kanidmPermissions = {
        owner = "kanidm";
        group = "kanidm";
      };
    in
    {
      "CLOUDFLARE/EMAIL" = { };
      "CLOUDFLARE/ZONE_API_TOKEN" = { };
      "CLOUDFLARE/DNS_API_TOKEN" = { };

      "KANIDM/ADMIN_PASSWORD" = { };
      "KANIDM/IDM_ADMIN_PASSWORD" = { };
      "KANIDM/PROVISIONING_JSON" = kanidmPermissions // {
        sopsFile = ./provisioning.json;
        restartUnits = [ "kanidm.service" ];
        format = "json";
        key = "";
      };
    }
    // (
      config.services.kanidm.provision.systems.oauth2
      |> lib.filterAttrs (_: client: !client.public)
      |> mapAttrs' (
        clientId: _: nameValuePair "KANIDM/OAUTH2/${toUpper clientId}_SECRET" kanidmPermissions
      )
    );

  services.kanidm = {
    package = pkgs.kanidmWithSecretProvisioning_1_12;

    server = {
      enable = true;
      settings =
        let
          certDirectory = config.security.acme.certs."auth.${self.data.site.domain}".directory;
        in
        rec {
          version = "2";
          domain = "auth.${self.data.site.domain}";
          origin = "https://${domain}";

          bindaddress = "[::]:8443";

          tls_key = "${certDirectory}/key.pem";
          tls_chain = "${certDirectory}/fullchain.pem";

          http_client_address_info.x-forward-for =
            (
              self.data.network.subnets
              |> map (subnet: [
                subnet.ipv4.cidr
                subnet.ipv6.cidr
              ])
              |> flatten
              |> filterEmpty
            )
            ++ [ self.data.network.cluster.cidr ];

          online_backup = {
            versions = 7;
            path = "/var/lib/kanidm/backup";
            schedule = "0 3 * * *"; # daily at 3am
          };
        };
    };

    provision = {
      enable = true;
      adminPasswordFile = "/run/credentials/kanidm.service/ADMIN_PASSWORD";
      idmAdminPasswordFile = "/run/credentials/kanidm.service/IDM_ADMIN_PASSWORD";

      # Used for providing information about users that I'd rather not be public.
      extraJsonFile = config.sops.secrets."KANIDM/PROVISIONING_JSON".path;
      groups = {
        sysadmin.members = [ "james" ];

        family.members = [
          "james"
          "savannah"
          "barbara"
        ];

        cloud.members = [
          "family"
          "simon"
        ];
      };

      # Generate OAuth2 Basic Secrets using `cat /dev/urandom | tr --complement --delete 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkpqrstuvwxyz0123456789' | head --bytes 48`
      systems.oauth2 = {
        nextcloud = {
          displayName = "Nextcloud";
          originUrl = "https://nc.${self.data.site.domain}/apps/user_oidc/code";
          originLanding = "https://nc.${self.data.site.domain}";
          basicSecretFile = config.sops.secrets."KANIDM/OAUTH2/NEXTCLOUD_SECRET".path;

          scopeMaps.cloud = [
            "openid"
            "profile"
            "email"
            "groups"
          ];
        };

        hassio = {
          displayName = "Home Assistant";
          originUrl = "https://hassio.${self.data.site.domain}/auth/oidc/callback";
          originLanding = "https://hassio.${self.data.site.domain}/auth/oidc/welcome";
          basicSecretFile = config.sops.secrets."KANIDM/OAUTH2/HASSIO_SECRET".path;

          scopeMaps.family = [
            "openid"
            "profile"
            "email"
            "groups"
          ];
        };

        immich = {
          displayName = "Immich";
          originUrl = [
            "https://photos.${self.data.site.domain}/auth/login"
            "https://photos.${self.data.site.domain}/user-settings"
            "app.immich:///oauth-callback"
          ];
          originLanding = "https://photos.${self.data.site.domain}";
          basicSecretFile = config.sops.secrets."KANIDM/OAUTH2/IMMICH_SECRET".path;

          scopeMaps.cloud = [
            "openid"
            "profile"
            "email"
          ];
          claimMaps.immich_role = {
            joinType = "csv";
            valuesByGroup = {
              sysadmin = [ "admin" ];
              cloud = [ "user" ];
            };
          };
        };

        grafana = {
          displayName = "Grafana";
          originUrl = "https://grafana.${self.data.site.domain}/login/generic_oauth";
          originLanding = "https://grafana.${self.data.site.domain}";
          public = true;

          scopeMaps.sysadmin = [
            "openid"
            "profile"
            "email"
            "groups"
          ];
          claimMaps.grafana_role = {
            joinType = "array";
            valuesByGroup = {
              sysadmin = [ "admin" ];
            };
          };
        };

        hermes = {
          displayName = "Agent Dashboard";
          originUrl = "https://agent.${self.data.site.domain}/auth/callback";
          originLanding = "https://agent.${self.data.site.domain}";
          public = true;

          scopeMaps.cloud = [
            "openid"
            "profile"
            "email"
          ];
        };

        incus = {
          displayName = "Incus";
          originUrl = "https://incus.${self.data.site.domain}/oidc/callback";
          originLanding = "https://incus.${self.data.site.domain}/ui/";
          public = true;

          scopeMaps.sysadmin = [
            "openid"
            "profile"
            "email"
            "groups"
          ];
        };
      };
    };
  };

  server = {
    dashboard.items.auth = {
      title = "Kanidm Identity";
      icon = "sh-kanidm";
    };

    proxy.virtualHosts.auth = {
      public = true;
      extraConfig =
        let
          cfg = config.services.kanidm.server.settings;
        in
        ''
          reverse_proxy {
            to https://${cfg.bindaddress}
            transport http {
              tls_insecure_skip_verify
            }
          }
        '';
    };
  };

  systemd.services.kanidm = {
    after = [ "acme-auth.${self.data.site.domain}.service" ];
    serviceConfig.LoadCredential =
      let
        inherit (config.sops) secrets;
      in
      [
        "ADMIN_PASSWORD:${secrets."KANIDM/ADMIN_PASSWORD".path}"
        "IDM_ADMIN_PASSWORD:${secrets."KANIDM/IDM_ADMIN_PASSWORD".path}"
      ];
  };

  security.acme = {
    acceptTerms = true;
    defaults = {
      email = self.data.site.adminEmail;
      dnsResolver = "1.1.1.1:53";
      dnsProvider = "cloudflare";
      credentialFiles = {
        CLOUDFLARE_EMAIL_FILE = config.sops.secrets."CLOUDFLARE/EMAIL".path;
        CLOUDFLARE_DNS_API_TOKEN_FILE = config.sops.secrets."CLOUDFLARE/DNS_API_TOKEN".path;
        CLOUDFLARE_ZONE_API_TOKEN_FILE = config.sops.secrets."CLOUDFLARE/ZONE_API_TOKEN".path;
      };
    };

    certs."${config.services.kanidm.server.settings.domain}" = {
      reloadServices = [ "kanidm.service" ];
      group = "kanidm";
    };
  };

  host.persistence.directories = [
    {
      directory = "/var/lib/kanidm";
      backup = "critical";
    }
  ];

  server.network.openPortsForSources.${config.server.ioPrimaryHost}.tcp = [ 8443 ];
}
