# Hardware Facter

## Purpose

Uses [NixOS Facter](https://github.com/nix-community/nixos-facter) reports as the machine-readable hardware inventory for every host.
GPU drivers, accelerator flags and package variants then follow the machine instead of hand-maintained host lists.

## Entry Point

- **Loader**: [`modules/nixos/core/hardware/facter.nix`](../../../../../modules/nixos/core/hardware/facter.nix)
- **GPU detection**: [`modules/nixos/core/hardware/graphics.nix`](../../../../../modules/nixos/core/hardware/graphics.nix)

## Architecture / Services / Scope

Each host can provide `hosts/<type>/<host>/facter.json`.
When the file exists, the loader sets `hardware.facter.reportPath` to it and defaults `hardware.facter.enable` to `false`.
Hosts opt in explicitly, because enabling Facter also changes boot, firmware, graphics and network settings.
`hosts/desktop/nixmi` enables it and disables the parts the repository already owns:

```nix
hardware.facter = {
  enable = true;
  detected.dhcp.enable = false;
  detected.graphics.amd.enable = false;
};
```

`hardware.graphics.hasNvidia`, `hasAmd`, `hasIntegratedAmd`, `hasDiscreteAmd` and `hasAcceleration` are read-only options derived from the report.
AMD device IDs below `0x6000` count as integrated, so Raphael (`13c0`), Phoenix (`15bf`) and Cezanne (`1638`) classify as iGPUs while Navi and Polaris IDs classify as discrete.
The repository derives no global vendor preference; Voxtype applies its own iGPU rule, and accelerator allocation stays NVIDIA-first.
`hardware.graphics` also derives `hardware.nvidia.prime.nvidiaBusId` and `hardware.nvidia.prime.amdgpuBusId` from each card's `sysfs_bus_id`.
`hardware.graphics.nvidiaBootedUserspace.enable` defaults to `hasNvidia`; see [NVIDIA Booted Userspace](nvidia_booted_userspace.md).
`allocations.accelerators` defaults to the same GPU detection.
NVIDIA hardware gets `cuda`, AMD-only hardware gets `rocm`, and dual-GPU hosts prefer `cuda` because OpenMPI asserts against enabling both.
`/opt/rocm` is only linked when a discrete AMD GPU is present; integrated AMD still gets the amdgpu/Mesa stack but no ROCm compute environment.

## Report Shape

`config.hardware.facter.report` is the parsed JSON as plain Nix attrsets and lists.
The top-level keys are `version`, `system`, `virtualisation`, `uefi`, `hardware` and `smbios`.

```nix
{
  version = 1;
  system = "x86_64-linux";
  virtualisation = "none";
  uefi = {
    supported = true;
    platform_size = 64;
  };
  hardware = {
    cpu = [
      {
        architecture = "x86_64";
        vendor_name = "AuthenticAMD";
        model_name = "AMD Ryzen 9 9950X3D 16-Core Processor";
        features = [ "sse" "sse2" "avx" "avx2" /* ... */ ];
      }
    ];
    graphics_card = [
      {
        sysfs_bus_id = "0000:01:00.0";
        vendor = {
          hex = "10de";
          name = "nVidia Corporation";
          value = 4318;
        };
        driver_modules = [ "nvidia" ];
      }
    ];
    network_interface = [
      {
        model = "Ethernet network interface";
        mac_address = "00:11:22:33:44:55";
        unix_device_names = [ "eth0" ];
        sub_class.name = "Ethernet";
      }
    ];
    disk = [ /* ... */ ];
    monitor = [ /* ... */ ];
    bluetooth = [ /* ... */ ];
    usb = [ /* ... */ ];
  };
  smbios = {
    system = { manufacturer = "..."; product = "..."; };
    board = { manufacturer = "..."; product = "..."; };
  };
}
```

The `hardware` attrset also contains `bios`, `bridge`, `camera`, `hub`, `keyboard`, `memory`, `mouse`,
`network_controller`, `pci`, `sound`, `storage_controller`, `system`, `usb` and `usb_controller`.
Most entries carry `class_list`, `vendor`, `device`, `model`, `sysfs_id`, `driver`, `driver_modules` and `resources` when detected.

## Generating a Report

Run this on the target host as root, from the repository root:

```sh
sudo nix run nixpkgs#nixos-facter -- -o facter.json
sudo mv facter.json hosts/<type>/<host>/facter.json
sudo chown "$USER":users hosts/<type>/<host>/facter.json
```

The report must be part of the flake source, so track the file with Jujutsu or Git before rebuilding.
`hosts/desktop/nixmi/facter.json` is the first committed report and drives nixmi GPU, accelerator and PRIME detection.
`--ephemeral` does not remove data; it adds swap entries and keeps `/dev/disk/by-diskseq` names.
`--swap` adds swap entries only.

Then verify the detected values:

```sh
nix eval .#nixosConfigurations.<host>.config.hardware.graphics.hasNvidia --json
nix eval .#nixosConfigurations.<host>.config.hardware.graphics.hasIntegratedAmd --json
nix eval .#nixosConfigurations.<host>.pkgs.config.cudaSupport --json
nix eval .#nixosConfigurations.<host>.pkgs.config.rocmSupport --json
```

## What Facter Covers

With `enable = true` on nixmi, Facter adds:

- `nixpkgs.hostPlatform`, firmware, AMD microcode and GRUB EFI support.
- `boot.initrd.kernelModules` for `amdgpu` and `nvidia`.
- Detected initrd storage and keyboard modules, including `thunderbolt`.
- AMD `amd_pstate=active` kernel argument.
- Detection drivers and values for `hardware.facter.detected.*`.

It does not own the repository's NVIDIA PRIME offload policy, storage layout, LUKS, ephemeral tmpfs, kernel package, custom modules or Mesa overrides.
`hardware.storage.root.facter.serial` selects the root disk from the report and defaults `devPath` to its `/dev/disk/by-id` name.

## Privacy

Raw reports include unique identifiers: disk, monitor, USB, Bluetooth, sound, mouse and controller serials, plus possible UUIDs and MAC addresses.
The committed `hosts/desktop/nixmi/facter.json` drops keys matching `uuid`, `hw_addr` and `mac_address`, and drops `serial` keys outside `hardware.disk`.
`hosts/server/nixito/facter.json` keeps the Ethernet `mac_address` because the host's `.link` rule references it to rename the NIC to `lan0`.
Disk serials remain because `hardware.storage.root.facter.serial` selects the root disk from them.
Do not commit an otherwise unredacted report to a public repository; keep the original locally or in a private store.
`nixos-facter` has no built-in redaction flag, but `--hardware` selects probes.
Omitting `usb`, `monitor`, `bluetooth`, `sound` and `scsi` avoids those sections,
while `block` still exposes disk serials and supplies the initrd modules Facter needs.
Redact after generation rather than dropping `block`, unless you restore the manual initrd module list.

## Operational Notes / Assumptions

- Missing reports are ignored, so hosts without one keep their existing manual hardware configuration.
- `sysfs_bus_id` uses `domain:bus:device.function` in hexadecimal; the module rewrites it to NixOS `PCI:bus@domain:device:function` decimal form.
- Facter's DHCP module stays disabled on NetworkManager hosts to avoid competing interface definitions.
