{
  config,
  lib,
  pkgs,
  modulesPath,
  self,
  ...
}:
let
  inherit (builtins)
    head
    ;
  inherit (lib)
    mkForce
    findFirst
    ;

  port = 8443;
in
{
  imports = [ ./hardware.nix ];

  #FIXME: shared server profile imports `profiles/headless.nix` which we need to disable for TTY etc.
  disabledModules = [ "${modulesPath}/profiles/headless.nix" ];
  boot = {
    secure.enable = true;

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

  networking.vlans.eth1 = {
    id = self.data.network.cluster.vlan;
    interface =
      (findFirst (i: i.sub_class.name == "Ethernet")
        (throw "No ethernet interface found in facter report")
        config.hardware.facter.report.hardware.network_interface
      ).unix_device_names
      |> head;
  };
  networking.networkmanager.unmanaged = [ "interface-name:eth1" ];

  virtualisation = {
    libvirtd = {
      enable = true;
      qemu.swtpm.enable = true;
    };

    spiceUSBRedirection.enable = true;

    incus = {
      enable = true;
      ui.enable = true;

      preseed = {
        config = {
          "core.https_address" = ":${toString port}";

          "oidc.issuer" = "https://auth.${self.data.site.domain}/oauth2/openid/incus";
          "oidc.client.id" = "incus";
          "oidc.scopes" = "openid profile email groups";
          "oidc.claim" = "preferred_username";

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
            driver = "dir";
            config = {
              source = "/var/lib/incus/storage-pools/default";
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
                network = "incusbr0";
                type = "nic";
              };
            };
          }
        ];
      };
    };
  };

  server = {
    network.openPortsForSources = {
      lan.tcp = [ port ];
      cluster.tcp = [ port ];
    };

    monitoring.logs.dropUnits = [
      "incus.service"
      "incus-startup.service"
      "incus-preseed.service"
      "incus-user.service"
    ];
  };

  environment.systemPackages = with pkgs; [
    virtiofsd
    virtio-win
  ];
}
