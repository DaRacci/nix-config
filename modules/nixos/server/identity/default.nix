_:
{
  config,
  pkgs,
  lib,
  self,
  ...
}:

let
  inherit (builtins)
    elemAt
    match
    ;
  inherit (lib)
    hasPrefix
    hasSuffix
    mkAfter
    mkIf
    mkEnableOption
    mkOption
    removePrefix
    removeSuffix
    toInt
    types
    literalExpression
    ;
  inherit (pkgs) kanidmWithSecretProvisioning_1_12;
  inherit (types)
    attrsOf
    bool
    int
    listOf
    nullOr
    oneOf
    str
    submodule
    ;

  cfg = config.server.identity;
  bindPort = toInt (elemAt (match ".*:([0-9]+)" cfg.bindAddress) 0);
  bindHost = elemAt (match "(.*):[0-9]+" cfg.bindAddress) 0;
  provisionHost =
    if bindHost == "[::]" || bindHost == "::" then
      "::1"
    else if bindHost == "0.0.0.0" then
      "127.0.0.1"
    else if hasPrefix "[" bindHost then
      removeSuffix "]" (removePrefix "[" bindHost)
    else
      bindHost;
  domainSuffix = ".${self.data.site.domain}";
  vhostName =
    if hasSuffix domainSuffix cfg.domain then removeSuffix domainSuffix cfg.domain else "auth";
in
{
  options.server.identity = {
    enable = mkEnableOption "Kanidm identity provider";

    domain = mkOption {
      type = str;
      default = "auth.${self.data.site.domain}";
      defaultText = literalExpression "auth.\${self.data.site.domain}";
      description = "Domain served by the Kanidm identity provider.";
    };

    domainRoot = mkOption {
      type = str;
      default = "auth";
      description = "Root path for the Kanidm identity provider domain. Defaults to <literal>auth</literal>.";
    };

    tlsCertificateDomain = mkOption {
      type = str;
      default = cfg.domain;
      defaultText = literalExpression "\${cfg.domain}";
      description = ''
        Domain used for the ACME TLS certificate.
        Defaults to the same value as <option>server.identity.domain</option>.
      '';
    };

    bindAddress = mkOption {
      type = str;
      default = "[::]:8443";
      description = "Address and port Kanidm binds to.";
    };

    backupSchedule = mkOption {
      type = str;
      default = "0 3 * * *";
      description = "Cron schedule for automated Kanidm online backups.";
    };

    backupPath = mkOption {
      type = str;
      default = "/var/lib/kanidm/backup";
      description = "Filesystem path for Kanidm backup storage.";
    };

    backupVersions = mkOption {
      type = int;
      default = 7;
      description = "Number of Kanidm backup versions to retain.";
    };

    acmeEmail = mkOption {
      type = str;
      default = self.data.site.adminEmail;
      defaultText = literalExpression "admin@''${self.data.site.domain}";
      description = "Email address for ACME certificate registration.";
    };

    kanidm = {
      groups = mkOption {
        type = attrsOf (submodule {
          options = {
            members = mkOption {
              type = listOf str;
              default = [ ];
              description = "Members of the Kanidm group.";
            };
          };
        });
        default = { };
        description = "Kanidm groups to provision on startup.";
      };

      oauth2 = mkOption {
        type = attrsOf (
          submodule (_: {
            options = {
              displayName = mkOption {
                type = str;
                description = "Display name for the OAuth2 client.";
              };

              originUrl = mkOption {
                type = oneOf [
                  str
                  (listOf str)
                ];
                description = "Origin URL or list of URLs for the OAuth2 client callback.";
              };

              originLanding = mkOption {
                type = str;
                description = "Landing URL after OAuth2 login.";
              };

              basicSecretFile = mkOption {
                type = nullOr str;
                default = null;
                description = "Path to the OAuth2 client basic secret file. Required for confidential (non-public) clients; public clients using PKCE should omit this.";
              };

              public = mkOption {
                type = bool;
                default = false;
                description = "Whether the OAuth2 client uses PKCE (public client).";
              };

              scopeMaps = mkOption {
                type = attrsOf (listOf str);
                default = { };
                description = "Mapping of group names to allowed scopes.";
              };

              claimMaps = mkOption {
                type = attrsOf (submodule {
                  options = {
                    joinType = mkOption {
                      type = str;
                      default = "array";
                      description = "Join type for claim values (array or csv).";
                    };
                    valuesByGroup = mkOption {
                      type = attrsOf (listOf str);
                      default = { };
                      description = "Mapping of group names to claim values.";
                    };
                  };
                });
                default = { };
                description = "Claim maps for the OAuth2 client.";
              };
            };
          })
        );
        default = { };
        description = ''
          OAuth2 clients to register in Kanidm on startup.
          Each attribute name is the client ID.
        '';
      };

      adminPasswordFile = mkOption {
        type = str;
        description = "Path to the Kanidm admin password file (used via LoadCredential).";
      };

      idmAdminPasswordFile = mkOption {
        type = str;
        description = "Path to the Kanidm IDM admin password file (used via LoadCredential).";
      };

      provisioningJsonFile = mkOption {
        type = str;
        description = "Path to the Kanidm provisioning JSON file containing sensitive user data.";
      };
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = hasSuffix domainSuffix cfg.domain;
        message = "server.identity.domain (${cfg.domain}) must be a subdomain of ${self.data.site.domain}; domains outside it require separate proxy configuration.";
      }
    ];

    services.kanidm = {
      package = kanidmWithSecretProvisioning_1_12;

      server = {
        enable = true;
        settings = {
          version = "2";
          domain = cfg.domain;
          origin = "https://${cfg.domain}";

          bindaddress = cfg.bindAddress;

          tls_key = "${config.security.acme.certs.${cfg.tlsCertificateDomain}.directory}/key.pem";
          tls_chain = "${config.security.acme.certs.${cfg.tlsCertificateDomain}.directory}/fullchain.pem";

          http_client_address_info.x-forward-for = [
            self.data.network.cluster.hosts.${config.server.ioPrimaryHost}
          ];

          online_backup = {
            versions = cfg.backupVersions;
            path = cfg.backupPath;
            schedule = cfg.backupSchedule;
          };
        };
      };

      provision = {
        enable = true;
        instanceUrl = "https://${cfg.tlsCertificateDomain}:${toString bindPort}";
        acceptInvalidCerts = false;
        adminPasswordFile = "/run/credentials/kanidm.service/ADMIN_PASSWORD";
        idmAdminPasswordFile = "/run/credentials/kanidm.service/IDM_ADMIN_PASSWORD";

        extraJsonFile = cfg.kanidm.provisioningJsonFile;
        groups = cfg.kanidm.groups;
        systems.oauth2 = cfg.kanidm.oauth2;
      };
    };

    # Provisioning connects to the selected listener directly while verifying the TLS certificate.
    networking.extraHosts = mkAfter "${provisionHost} ${cfg.tlsCertificateDomain}";

    server = {
      dashboard.items.${vhostName} = {
        title = "Kanidm Identity";
        icon = "sh-kanidm";
      };

      proxy.virtualHosts.${vhostName} = {
        public = true;
        ports = [ bindPort ];
        extraConfig = ''
          reverse_proxy {
            to https://${cfg.bindAddress}
            transport http {
              tls_server_name ${cfg.tlsCertificateDomain}
            }
          }
        '';
      };
    };

    systemd.services.kanidm = {
      after = [ "acme-${cfg.tlsCertificateDomain}.service" ];
      serviceConfig.LoadCredential = [
        "ADMIN_PASSWORD:${cfg.kanidm.adminPasswordFile}"
        "IDM_ADMIN_PASSWORD:${cfg.kanidm.idmAdminPasswordFile}"
      ];
    };

    security.acme = {
      acceptTerms = true;
      defaults = {
        email = cfg.acmeEmail;
        dnsResolver = "1.1.1.1:53";
        dnsProvider = "cloudflare";
        credentialFiles = {
          CLOUDFLARE_EMAIL_FILE = config.sops.secrets."CLOUDFLARE/EMAIL".path;
          CLOUDFLARE_DNS_API_TOKEN_FILE = config.sops.secrets."CLOUDFLARE/DNS_API_TOKEN".path;
          CLOUDFLARE_ZONE_API_TOKEN_FILE = config.sops.secrets."CLOUDFLARE/ZONE_API_TOKEN".path;
        };
      };

      certs.${cfg.tlsCertificateDomain} = {
        reloadServices = [ "kanidm.service" ];
        group = "kanidm";
      };
    };
  };
}
