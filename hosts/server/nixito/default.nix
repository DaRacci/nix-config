{
  config,
  lib,
  pkgs,
  modulesPath,
  self,
  ...
}:
let
  inherit (lib)
    findFirst
    mkForce
    ;

  port = 443;

  ethernetInterface =
    findFirst (i: i.sub_class.name == "Ethernet") (throw "No ethernet interface found in facter report")
      config.hardware.facter.report.hardware.network_interface;
  ethernetMac =
    ethernetInterface.mac_address
      or (throw "No mac_address found for ethernet interface in facter report");

  bridgeUuid = "86243c60-b4fb-4a32-996f-d284697128a3";
  bridgePortUuid = "a51885be-16cc-4c6f-a927-2ef3a81a542b";
in
{
  imports = [ ./hardware.nix ];

  #FIXME: shared server profile imports `profiles/headless.nix` which we need to disable for TTY etc.
  disabledModules = [ "${modulesPath}/profiles/headless.nix" ];
  boot = {
    secure.enable = true;
    # Temporary during PVE migration because the old ZFS pool has the same name as nixito root.
    zfs.devNodes = "/dev/mapper";
    kernelParams = [
      "panic=1"
      "boot.panic_on_fail"
      "amd_iommu=on"
      "iommu=pt"
    ];

    # AMD-V has to be visible to guests
    kernelModules = [
      "kvm-amd"
      "vfio"
      "vfio_iommu_type1"
      "vfio_pci"
    ];
    extraModprobeConfig = ''
      options kvm_amd nested=1
    '';
  };

  proxmoxLXC.enable = mkForce false;
  host.device.isVirtual = false;

  security.apparmor.enable = true;

  sops.secrets = {
    "CLOUDFLARE/EMAIL" = { };
    "CLOUDFLARE/DNS_API_TOKEN" = { };
    "CLOUDFLARE/ZONE_API_TOKEN" = { };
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
    certs."incus.${self.data.site.domain}" = { };
  };

  networking = {
    vlans.eth1 = {
      id = self.data.network.cluster.vlan;
      interface = "lan0";
    };

    networkmanager = {
      unmanaged = [ "interface-name:eth1" ];

      # Stop NetworkManager creating a competing lan0 profile before the declarative bridge profiles load.
      settings.main.no-auto-default = "*";

      ensureProfiles.profiles = {
        br0 = {
          connection = {
            id = "br0";
            uuid = bridgeUuid;
            type = "bridge";
            interface-name = "br0";
            autoconnect = true;
            autoconnect-slaves = 1;
          };
          bridge = {
            stp = false;
            mac-address = ethernetMac;
          };
          ipv4.method = "auto";
          ipv6 = {
            method = "auto";
            addr-gen-mode = "default";
            dhcp-duid = "00:04:98:49:01:14:fb:1c:05:1d:4a:2e:9a:d9:1f:74:ee:47";
            dhcp-iaid = "b8:bd:9b:bf";
          };
        };

        lan0-port = {
          connection = {
            id = "lan0-port";
            uuid = bridgePortUuid;
            type = "ethernet";
            interface-name = "lan0";
            master = bridgeUuid;
            slave-type = "bridge";
            autoconnect = true;
          };
        };
      };
    };
  };

  systemd.network.links."10-lan0" = {
    matchConfig.MACAddress = ethernetMac;
    linkConfig.Name = "lan0";
  };

  virtualisation = {
    libvirtd = {
      enable = true;
      qemu.swtpm.enable = true;
    };

    spiceUSBRedirection.enable = true;

    incus = {
      enable = true;
      ui.enable = true;
      useACMEHost = "incus.${self.data.site.domain}";

      preseed = {
        config = {
          "core.https_address" = ":${toString port}";

          # Metrics endpoint scraped by Prometheus on the monitoring primary host (TLS client certificate auth)
          "core.metrics_address" = ":8444";

          "oidc.issuer" = "https://auth.${self.data.site.domain}/oauth2/openid/incus";
          "oidc.client.id" = "incus";
          "oidc.scopes" = "openid profile email groups";

          "logging.loki.target.type" = "loki";
          "logging.loki.target.address" =
            "http://${config.server.monitoringPrimaryHost}.${self.data.network.cluster.domain}:3100";
          "logging.loki.target.instance" = "incus";
          "logging.loki.logging.level" = "info";
          "logging.loki.types" = "lifecycle,logging,network-acl";
        };

        networks = [
          {
            name = "incusbr0";
            type = "bridge";
            config = {
              "ipv4.address" = "10.100.0.1/24";
              "ipv4.nat" = "true";
              "ipv6.address" = "none";
            };
          }
        ];

        storage_pools = [
          {
            name = "default";
            driver = "zfs";
            config = {
              source = "rpool/incus";
            };
          }
        ];

        profiles = [
          {
            name = "default";
            devices = {
              root = {
                path = "/";
                pool = "default";
                type = "disk";
              };
              eth0 = {
                name = "eth0";
                nictype = "bridged";
                parent = "br0";
                type = "nic";
              };
            };
          }
          {
            name = "nix-pool";
            config = {
              "security.privileged" = "false";
              "security.idmap.isolated" = "true";
            };
            devices = {
              nixstore = {
                type = "disk";
                path = "/nix/store";
                source = "/run/nixito/pool/merged/nix/store";
                readonly = "true";
                shift = "true";
              };
              nixdb = {
                type = "disk";
                path = "/nix/var/nix/db";
                source = "/var/lib/nixito/pool/state/db";
                readonly = "true";
                shift = "true";
              };
              nixsocket = {
                type = "disk";
                path = "/nix/var/nix/daemon-socket";
                source = "/var/lib/nixito/pool/state/daemon-socket";
                readonly = "true";
                shift = "true";
              };
            };
          }
        ];
      };
    };
  };

  server = {
    nixPool = {
      enable = true;
      signing = {
        poolPublicKey = "nixito-pool-1:Wxe0TyqgkeOf1OLyvxl9CwhimJvHBRDhD/avj2Wexs4=";
        hostKeySecret = "NIX_HOST_SIGNING_KEY";
        hostPublicKey = "nixito-host-1:SIdocMpWJiwrknz4K2qdE7jIqeKDfdbb7BGhN+GYWo0=";
      };
    };

    network.openPortsForSources = {
      lan.tcp = [ port ];
      cluster.tcp = [ port ];
      nixmon.tcp = [ 8444 ];
    };

    monitoring.scrapeConfigs.incus = {
      host = "nixito.cluster";
      port = 8444;
      scheme = "https";
      metrics_path = "/1.0/metrics";
      tls_server_name = "incus.${self.data.site.domain}";
      tls_ca_file = ../nixmon/secrets/metrics-tls/LETSENCRYPT_ROOT_CA.pem;
    };

    monitoring.logs.dropUnits = [
      "incus.service"
      "incus-startup.service"
      "incus-preseed.service"
      "incus-user.service"
    ];
  };

  # Trust the Fleet CA Incus metrics intermediate CA with Incus (clients present leaf + intermediate)
  systemd.services.incus-metrics-certificate = {
    description = "Trust the fleet Incus metrics client CA";
    wantedBy = [ "multi-user.target" ];
    after = [ "incus.service" ];
    requires = [ "incus.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ca=${config.sops.secrets."metrics-tls/CA_CERT".path}
      incus=${config.virtualisation.incus.package}/bin/incus
      want=$(${pkgs.openssl}/bin/openssl x509 -in "$ca" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d ':' | tr 'A-F' 'a-f')
      have_raw=$($incus config trust list --format json | ${pkgs.jq}/bin/jq -r '.[] | select(.name == "incus-metrics-ca") | .fingerprint' | head -n1)
      have=$(printf '%s' "$have_raw" | tr -d ':' | tr 'A-F' 'a-f')
      if [ "$want" != "$have" ]; then
        if [ -n "$have_raw" ]; then
          $incus config trust remove "$have_raw"
        fi
        $incus config trust add-certificate "$ca" --type=metrics --name incus-metrics-ca
      fi
    '';
  };

  environment.systemPackages = with pkgs; [
    virtiofsd
    virtio-win
  ];
}
