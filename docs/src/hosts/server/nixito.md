# NixIto - Nested Virtualisation Host

## Purpose

`nixito` is the bare-metal virtualisation host.
NixOS runs directly on the hardware and hosts a Proxmox VE VM managed by Incus, which acts as a landing zone for workloads migrated off the existing Proxmox cluster.
Over time those workloads move onto native NixOS virtualisation and the nested Proxmox VM is retired.

## Entry Point

- **Main file**: [`hosts/server/nixito/default.nix`](../../../../hosts/server/nixito/default.nix)
- **Supporting files**: `hardware.nix`, `facter.json`, `alloy/`

## Architecture / Services / Scope

### Storage

- The root NVMe is partitioned by `hardware.storage`: an unencrypted 512 MiB ESP at `/boot` with LUKS2 holding a ZFS pool, unlocked with FIDO2/TPM2 tokens and a passphrase fallback.
- `rpool/root` is mounted at `/` and `rpool/nix` at `/nix`.
  Incus creates and manages `rpool/incus` on first preseed as its `zfs` storage pool dataset.
- `hardware.storage.maintenance.enable = true` enables weekly ZFS scrubs and boot-time pool expansion; NixOS's default weekly TRIM timer is active.

### Nested virtualisation

- The host opts out of the Proxmox LXC server profile with `proxmoxLXC.enable = false` and declares itself physical with `host.device.isVirtual = false`; the rest comes from the shared server profile.
- `boot.kernelModules` loads `kvm-amd`, and `boot.extraModprobeConfig` sets `options kvm_amd nested=1`.
  Nested AMD-V virtualisation is required for the Proxmox VE guest to start its own KVM machines.
- `boot.kernelParams` sets `amd_iommu=on` and `iommu=pt`, and `boot.kernelModules` loads `vfio`, `vfio_iommu_type1` and `vfio_pci`, so PCIe devices such as a ZFS HBA can be passed through to the Proxmox VM.
- `networking.vlans.eth1` maps the Proxmox SDN `cluster` VLAN onto `enp4s0` so `server.network`'s `eth1` cluster IPv6 address has a real interface.
- `virtualisation.incus`, with the bundled `incus-ui-canonical` web UI, is the primary instance manager for containers and VMs.
  `virtualisation.libvirtd` with `qemu.swtpm`, SPICE USB redirection, `virtiofsd` and `virtio-win` is enabled alongside.
- PCIe passthrough cannot cross a nested hypervisor boundary, so guests that need passthrough are candidates for native NixOS virtualisation instead of the nested Proxmox VM.

### Incus

- `virtualisation.incus.preseed` declares platform configuration: `core.https_address = ":443"`, the `incusbr0`
  NAT bridge on `10.100.0.1/24` with IPv6 disabled, the `default` `zfs` storage pool sourced from `rpool/incus`,
  and the `default` profile with a root disk and `eth0` on `incusbr0`.
  `incus-preseed.service` runs `incus admin init --preseed` against the generated preseed after `incus.service` starts,
  updating or creating the declared entities without removing others.
- The bundled web UI is served at `https://incus.racci.dev/ui/` directly by Incus on TCP 443; AdGuard rewrites `incus.racci.dev` to `nixito.localdomain` like `pve.racci.dev`, and TCP 443 is opened to LAN and cluster sources.
  The TLS certificate is issued by `security.acme` through Cloudflare DNS-01 and bound with `virtualisation.incus.useACMEHost = "incus.racci.dev"` (Incus restarts on renewal).
  The raw HTTPS API and web UI share the listener; authorise clients with `incus config trust add <name>` or OIDC.
- The web UI supports Kanidm OIDC login for users in the sysadmin group.
  Incus forwards lifecycle, logging and network ACL events to Loki on `nixmon.cluster:3100`.
  Prometheus scrapes `/1.0/metrics` on `:8444` over mTLS: its shared `prometheus-metrics` client certificate comes
  from the `Metrics Intermediate CA`, Incus trusts that intermediate through `incus-metrics-certificate.service`,
  and Prometheus verifies the ACME server certificate against the pinned Let's Encrypt roots in `hosts/server/nixmon/secrets/metrics-tls/LETSENCRYPT_ROOT_CA.pem`.
  `monitoring.mtls.enable` also puts node, process, caddy, postgres and redis exporters behind mTLS with per-host server certificates from the same intermediate and the shared Prometheus client certificate.
  `monitoring.logs.dropUnits` skips the Incus systemd units in Alloy so their journal lines are not duplicated in Loki.
- Instances are not declarative: preseed covers platform objects only, so containers and VMs are created imperatively with `incus` or the web UI.

## Secrets

### Declared secrets

| Secret key | Purpose |
| ---------- | ------- |
| `SSH_PRIVATE_KEY` | Host SSH private key |
| `alloy/CA_CERT` | Alloy capture mTLS CA trust bundle |
| `alloy/SERVER_CERT` | Alloy capture server certificate chain |
| `alloy/SERVER_KEY` | Alloy capture server private key |

## References

- [Adding a New Host](../../development/adding_a_new_host.md)
- [Virtualisation](../../modules/nixos/core/virtualisation.md)
- [Monitoring](../../components/server_monitoring.md)
- [Monitoring Coordinator](../../hosts/server/nixmon.md)
