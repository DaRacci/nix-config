{
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  inherit (lib) mkForce;

  port = 8443;
in
{
  imports = [ ./hardware.nix ];

  #FIXME: shared server profile imports `profiles/headless.nix` which we need to disable for TTY etc.
  disabledModules = [ "${modulesPath}/profiles/headless.nix" ];
  boot.kernelParams = [
    "panic=1"
    "boot.panic_on_fail"
    # IOMMU for PCIe passthrough to the Proxmox VM (for example a ZFS HBA)
    "amd_iommu=on"
    "iommu=pt"
  ];

  proxmoxLXC.enable = mkForce false;
  host.device.isVirtual = false;

  # AMD-V has to be visible to guests
  boot.kernelModules = [
    "kvm-amd"
    "vfio"
    "vfio_iommu_type1"
    "vfio_pci"
  ];
  boot.extraModprobeConfig = ''
    options kvm_amd nested=1
  '';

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

  server.network.openPortsForSources = {
    lan.tcp = [ port ];
    cluster.tcp = [ port ];
  };

  environment.systemPackages = with pkgs; [
    virtiofsd
    virtio-win
  ];
}
