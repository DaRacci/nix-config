# Installation Guide

This guide covers various installation scenarios for the nix-config repository.

## Windows Subsystem for Linux (WSL)

### WSL Prerequisites

- Windows 10 version 2004 or newer, build 19041 or higher, or Windows 11
- WSL 2 enabled
- Administrator access to Windows

### Installation Steps

#### 1. Install WSL 2

```powershell
# Run in PowerShell as Administrator
wsl --install

# If WSL is already installed, ensure you're using WSL 2
wsl --set-default-version 2
```

#### 2. Setup NixOS for WSL

Download and install NixOS-WSL via [NixOS-WSL](https://github.com/nix-community/NixOS-WSL):

```powershell
# Download the latest NixOS-WSL tarball
# Import the NixOS-WSL distribution
wsl --import NixOS .\NixOS\ nixos-wsl.tar.gz --version 2

# Start the NixOS instance
wsl -d NixOS
```

#### 3. Configure NixOS-WSL

After starting your NixOS-WSL instance:

```bash
# Clone this repository
sudo git clone https://github.com/DaRacci/nix-config.git /etc/nixos

# Apply the WSL configuration
# Replace YOUR_WSL_HOSTNAME with your actual WSL hostname
sudo nixos-rebuild switch --flake /etc/nixos#YOUR_WSL_HOSTNAME
```

#### 4. WSL-Specific Features

The WSL configuration includes:

- SSH agent relay between Windows and WSL
- Hardware acceleration support for development
- Remote desktop capabilities
- Optimised for headless operation

## Native NixOS Installation

### Prerequisites

- NixOS installation media
- Target hardware
- Network connectivity
- Backup of important data

### Installation Process

#### 1. Boot from NixOS Installation Media

- Download NixOS ISO from [nixos.org](https://nixos.org/download.html)
- Create bootable USB/DVD
- Boot from installation media

#### 2. Network Configuration

```bash
# For WiFi connections
sudo systemctl start wpa_supplicant
wpa_cli
> add_network
> set_network 0 ssid "YourSSID"
> set_network 0 psk "YourPassword"
> enable_network 0
> quit

# Verify connectivity
ping nixos.org
```

#### 3. Disk Setup

Follow standard NixOS installation procedures for disk partitioning
and filesystem setup as described in the [NixOS manual](https://nixos.org/manual/nixos/stable/index.html#sec-installation).

#### 4. Generate Hardware Configuration

```bash
# Generate hardware configuration
nixos-generate-config --root /mnt

# Copy to your host configuration
mkdir -p /mnt/etc/nixos/hosts/{device-type}/{hostname}
cp /mnt/etc/nixos/hardware-configuration.nix /mnt/etc/nixos/hosts/{device-type}/{hostname}/hardware.nix

# Clone this repository
cd /mnt/etc/nixos
git clone https://github.com/DaRacci/nix-config.git .
```

#### 5. Customise Host Configuration

Edit `hosts/{device-type}/{hostname}/default.nix` and `hardware.nix` according to your needs.

#### 6. Install NixOS

```bash
# Install with your specific host configuration
nixos-install --flake .#{hostname}

# Set root password when prompted
```

For an encrypted root and TPM2 auto-unlock, see [Encrypted Root & TPM2 Unlock](guides/encrypted_root.md).

#### 7. Secure Boot (optional)

Secure Boot is provided by Lanzaboote through `boot.secure.enable = true` in the host configuration, which replaces systemd-boot and signs the generated Unified Kernel Images.

```nix
boot.secure.enable = true;
```

Keys are generated into `/var/lib/sbctl` on the first rebuild and persisted by the module.
`sbctl` is not added to the system profile, so invoke it from nixpkgs while enrolling:

```bash
sudo nix run nixpkgs#sbctl -- status   # Setup Mode: Enabled, Secure Boot: Disabled before enrolment
sudo nix run nixpkgs#sbctl -- verify   # boot files listed as signed
```

Reboot into the BIOS and enter Secure Boot Setup Mode, this may be called "Clear Secure Boot Keys" or something along those lines.
Boot the installed system, and enrol the generated keys:

```bash
sudo nix run nixpkgs#sbctl -- enroll-keys --microsoft
```

`--microsoft` keeps the Microsoft certificates in `db`, which option ROMs (GPUs, NICs) may rely on.
Reboot and check that `sbctl status` reports `Secure Boot: Enabled` and `Setup Mode: Disabled`.

Some AMI firmware drops its boot entries when the Secure Boot variables are cleared and falls back to the UEFI shell; in that case re-select the `NixOS` boot entry in firmware setup after enrolment.

With Secure Boot enabled, re-enrol the TPM2 token against PCR 7 as described in [Encrypted Root & TPM2 Unlock](guides/encrypted_root.md).

#### 8. Post-Installation

```bash
# Reboot into new system
reboot

# After reboot, ensure configuration is applied
sudo nixos-rebuild switch --flake /etc/nixos#{hostname}
```

## Existing NixOS System Migration

### From Traditional NixOS Configuration

#### 1. Backup Current Configuration

```bash
# Backup the current configuration, adjusting the path for flakes
sudo cp -r /etc/nixos /etc/nixos.backup
```

#### 2. Clone This Repository

```bash
# Clone to a working directory
git clone https://github.com/DaRacci/nix-config.git /tmp/nix-config
sudo cp -r /tmp/nix-config/* /etc/nixos/
```

#### 3. Create Host Configuration

```bash
# Create your host directory
sudo mkdir -p /etc/nixos/hosts/{device-type}/{hostname}

# Migrate your hardware configuration
sudo cp /etc/nixos.backup/hardware-configuration.nix /etc/nixos/hosts/{device-type}/{hostname}/hardware.nix

# Create default.nix based on your old configuration
# Edit to follow the new structure
```

#### 4. Test and Apply

```bash
# Test the new configuration
sudo nixos-rebuild build --flake .#{hostname}

# Apply if build succeeds
sudo nixos-rebuild switch --flake .#{hostname}
```
