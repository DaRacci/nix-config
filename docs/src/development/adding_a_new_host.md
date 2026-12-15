# Creating New Hosts

To add a new host to your configuration:

## 1. Create Host Directory Structure

```bash
# For a new desktop host named "mydesktop"
mkdir -p hosts/desktop/mydesktop

# For a new server host named "myserver"
mkdir -p hosts/server/myserver

# For a new laptop host named "mylaptop"
mkdir -p hosts/laptop/mylaptop
```

## 2. Create Required Configuration Files

Create `hosts/{device-type}/{hostname}/default.nix`:

```nix
{ self, pkgs, ... }:
{
  imports = [
    # Hardware configuration (required)
    ./hardware.nix

    # Optional: device-specific modules
    # "${self}/modules/nixos/custom-module.nix"
  ];

  # Host-specific configuration
  host = {
    device.isHeadless = false; # Set to true for servers
  };

  # Add your system configuration here
  # networking.hostName is automatically set from directory name
}
```

Create `hosts/{device-type}/{hostname}/hardware.nix`:

```nix
{ inputs, ... }:
{
  imports = [
    # Include relevant hardware modules
    inputs.nixos-hardware.nixosModules.common-cpu-amd
    inputs.nixos-hardware.nixosModules.common-pc-ssd

    # For laptops, also include:
    # inputs.nixos-hardware.nixosModules.common-pc-laptop
  ];

  # Boot configuration
  boot.loader = {
    systemd-boot.enable = true;
    efi.canTouchEfiVariables = true;
  };

  # Filesystem configuration; use disko for declarative disk setup
  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  # Add hardware-specific configuration
}
```

## 3. Add Hardware Acceleration

`allocations.accelerators` defaults to the GPU vendors detected in each host's `hosts/<type>/<host>/facter.json`.
Generate and commit the report as described in [Hardware Facter](../modules/nixos/core/facter.md): NVIDIA hardware gets `cuda`, AMD-only hardware gets `rocm`, and dual-GPU hosts prefer `cuda`.
To override the detected values, define the full `allocations.accelerators` attribute set in `flake/nixos/flake-module.nix`, because a definition replaces the detected default:

```nix
allocations.accelerators = {
  your-new-host = [ "cuda" ];
  your-amd-host = [ "rocm" ];
};
```

## 4. Build and Test

```bash
# Build the configuration; do not switch yet
sudo nixos-rebuild build --flake .#your-new-host

# Test the configuration
sudo nixos-rebuild test --flake .#your-new-host

# Switch to the new configuration
sudo nixos-rebuild switch --flake .#your-new-host
```
