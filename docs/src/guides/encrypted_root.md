# Encrypted Root & TPM2 Unlock

How the `hardware.storage` module lays out a LUKS-encrypted root and how to enrol a TPM2 or FIDO2 token so the disk unlocks without typing a passphrase on every boot.

## How it works

### Disk layout produced by `hardware.storage`

Enabling `hardware.storage` with `root.enableLuks = true` asks Disko for this GPT layout:

| Partition | Contents | Mounted at | Encrypted |
| --------- | -------- | ---------- | --------- |
| ESP, 512 MiB | `vfat` | `/boot` | no, the firmware and boot loader must read it |
| `root`, remaining space | LUKS2 container `cryptroot` holding btrfs or ZFS | `/`, `/nix` | yes |

Inside the LUKS container the [btrfs layout](../../../modules/nixos/core/hardware/storage/partitions/btrfs.nix) creates `@root` for `/` and `@nix` for `/nix`,
plus the `@persist` subvolumes when impermanence is enabled or `@swap` when physical swap is enabled.
With `root.fsType = "zfs"` the [ZFS layout](../../../modules/nixos/core/hardware/storage/partitions/zfs.nix) instead creates the pool named by `root.zfs.poolName` on `/dev/mapper/cryptroot`.
The pool uses `ashift=12` and `autotrim=on`, with `rpool/root` for `/` and `rpool/nix` for `/nix`, and `rpool/persist*` when impermanence is enabled.
ZFS root and extra datasets default to `compression=zstd`, `atime=off`, `xattr=sa`, and `acltype=posixacl`.

When ZFS is selected, `hardware.storage.maintenance.enable = true` enables weekly `zfs scrub` for the root pool.
`services.zfs.expandOnBoot` is enabled only for unencrypted ZFS roots; with LUKS the pool sits on `/dev/mapper/cryptroot`, where `zpool_part_disks` cannot find a partition sysfs entry.
Grow a LUKS-backed pool manually with `cryptsetup resize`, `zpool online -e rpool /dev/mapper/cryptroot` (or replace/attach the mirror device), and monitor with `zpool status`.
`services.zfs.trim` is enabled by default on NixOS.
The storage module sets `boot.zfs.forceImportRoot = false` and orders the initrd `zfs-import-rpool` service after `cryptsetup.target` so the pool is imported only after the LUKS container is open.
`networking.hostId` defaults to the first eight hex characters of the SHA-256 hash of `networking.hostName`.

```nix
# ZFS root inside LUKS, with extra datasets
hardware.storage = {
  enable = true;
  maintenance.enable = true;
  root = {
    enableLuks = true;
    fsType = "zfs";
    zfs = {
      poolName = "rpool";
      datasets = {
        mysickasspool.mountpoint = "/mysickasspool";
      };
    };
  };
};
```

The [LUKS partition module](../../../modules/nixos/core/hardware/storage/partitions/luks.nix) sets
`crypttabExtraOpts = [ "fido2-device=auto" "tpm2-device=auto" "token-timeout=10" ]`,
so the initrd tries a FIDO2 token and a TPM2 token before prompting for the passphrase and bounds the wait for a token device to ten seconds.
The generated unlock device is `boot.initrd.luks.devices.cryptroot`, mapped from `/dev/disk/by-partlabel/root`.
Only the passphrase keyslot exists after installation; token keyslots are enrolled explicitly.

### TPM2 support in the initrd

- `security.tpm2.enable` is enabled by the [security module](../modules/nixos/core/security.md) through `core.security`, which is on by default.
- `boot.initrd.systemd.tpm2.enable` defaults to `boot.initrd.systemd.package.withTpm2Units`, which is enabled for the default systemd package.
  It adds the `tpm_tis` and `tpm_crb` kernel modules to the initrd, supplies `tpm2-tss` and the `tpm2.target` and `systemd-tpm2-setup-early.service` units,
  and includes the `libcryptsetup-token-systemd-tpm2.so` cryptsetup token plugin used by the `tpm2-device=auto` option.
- On AMD platforms the TPM is usually the firmware fTPM, so enable it in firmware setup, for example the `AMD fTPM configuration` page on AMI boards.
  `Erase fTPM NV for factory reset` wipes the TPM state and breaks existing tokens; use it only when re-enrolling is intended.

## 1. Enable LUKS on a host

```nix
hardware.storage = {
  enable = true;
  root = {
    enableLuks = true;
    devPath = "/dev/disk/by-id/nvme-..."; # or select the disk with facter.serial
    label = "root";
  };
};
```

`devPath` is passed straight to Disko, so prefer the stable `/dev/disk/by-id/` name over `/dev/nvme0n1`.
Alternatively, `root.facter.serial` selects the disk from the hardware report and resolves `devPath` to its `/dev/disk/by-id/` path.

## 2. Install

```bash
nix run github:nix-community/disko -- --mode destroy,format,mount --flake .#<host>
# disko prompts for the LUKS passphrase when it formats the container
nixos-install --flake .#<host>
```

The passphrase is the only unlock method at this point, so the first boot stops at the initrd passphrase prompt.

### ZFS root: export the pool before rebooting

When `root.fsType = "zfs"`, the installer environment imports `rpool` to format and populate it.
If you reboot without exporting it, the pool is still marked as in use by the installer environment.
With `boot.zfs.forceImportRoot = false` the initrd import then loops for 60 seconds and fails, and `boot.panic_on_fail` panics the machine.
Always cleanly unmount and export before rebooting:

```bash
umount -R /mnt
zpool export rpool
reboot
```

If the machine already fails to boot with `zfs-import-rpool` stuck and panics, boot the installer again and export the pool from there:

```bash
cryptsetup open /dev/disk/by-partlabel/root cryptroot
zpool import -N -f rpool
zpool export rpool
cryptsetup close cryptroot
reboot
```

A one-off `zfs_force=1` kernel parameter also imports the pool and records this machine's `hostid`, but the bootloader must allow editing kernel parameters.

## 3. Enrol a TPM2 token

Run as root on the booted system, or from the installer with `nixos-enter --root /mnt`:

```bash
systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=0+2+4 /dev/disk/by-partlabel/root
```

Which PCRs to bind is a security and usability trade-off:

| Policy | Use when |
| ------ | -------- |
| `--tpm2-pcrs=7` | Secure Boot is enabled with `boot.secure.enable` and Lanzaboote; PCR 7 measures the Secure Boot policy and its keys |
| `--tpm2-pcrs=0+2+4` | Secure Boot is off; PCR 0, 2 and 4 measure firmware code, option ROMs and the boot manager and boot order |
| Add `+11` to the list | Unified kernel images only; PCR 11 measures the kernel, initrd and command line |

Without Secure Boot, PCR 7 does not measure a verified boot chain, so `0+2+4` is the strongest policy the platform offers until Secure Boot keys are enrolled.

Useful variants of the same command:

```bash
# list keyslots
systemd-cryptenroll /dev/disk/by-partlabel/root

# add a printed recovery key
systemd-cryptenroll --recovery-key /dev/disk/by-partlabel/root

# enrol a FIDO2 token
systemd-cryptenroll --fido2-device=auto /dev/disk/by-partlabel/root
```

The `fido2-device=auto` crypttab option makes the initrd try a FIDO2 keyslot during boot.
Enrolling adds a keyslot and leaves the existing passphrase slot in place.
Do not wipe the passphrase slot until another unlock path is confirmed working.

## 4. Boot behaviour

- When the TPM2 token verifies and the PCR values match, the root unlocks automatically.
- When verification fails because a PCR changed, the TPM state was cleared or the token is missing, the initrd falls back to the passphrase prompt.
- `token-timeout=10` bounds how long the initrd waits for a token device such as a FIDO2 key before it prompts for the passphrase.
- A headless host needs an out-of-band console such as an IP KVM to type that passphrase.

## 5. Re-enrol after PCR changes

Firmware updates, UEFI setting changes, Secure Boot key changes and fTPM resets change PCR values and leave the existing TPM2 slot unusable.
This includes a slot enrolled before Secure Boot was enabled, or before Lanzaboote or the Secure Boot keys changed, when the new boot policy needs a different PCR set.
Boot once with the passphrase, then replace the slot using the PCR policy that matches the current boot state:

```bash
systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/root
```

`--wipe-slot=tpm2` removes the old TPM2 keyslots before the new one is written; pick the PCR set from the policy table above that matches the current Secure Boot state.
The passphrase keyslot is preserved, so a future PCR change again falls back to the passphrase prompt.
If you later rotate Secure Boot keys or update firmware, re-enrol the token again after the change.

## Operational Notes / Assumptions

- The ESP and `/boot` stay unencrypted by design; only data inside the LUKS container is protected.
- With `root.fsType = "zfs"`, the ZFS pool lives on the LUKS mapper device.
- ZFS root pools are scrubbed weekly when `hardware.storage.maintenance.enable = true`.
- `services.zfs.expandOnBoot` is enabled only for unencrypted ZFS roots; LUKS-backed pools are grown manually.
- `allowDiscards = true` passes TRIM through to the NVMe, which keeps SSD wear low but reveals which blocks are in use.
- `bypassWorkqueues = true` maps to the `no-read-workqueue` and `no-write-workqueue` crypttab options and bypasses dm-crypt workqueues for better SSD throughput.
- Enrolling or wiping a keyslot changes only the LUKS2 header, so no rebuild or initramfs regeneration is required.
- A token with no enrolled keyslot is not used, and the initrd falls back to the passphrase prompt.

## References

- [Installation Guide](../installation.md)
- [Security Module](../modules/nixos/core/security.md)
- [Disko](https://github.com/nix-community/disko)
- [systemd-cryptenroll](https://www.freedesktop.org/software/systemd/man/latest/systemd-cryptenroll.html)
