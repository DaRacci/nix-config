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
- `rpool/root` is mounted at `/`, `rpool/nix` at `/nix`, and `rpool/nixpool` at `/var/lib/nixito/pool`.
  Incus creates and manages `rpool/incus` on first preseed as its `zfs` storage pool dataset.
- `hardware.storage.maintenance.enable = true` enables weekly ZFS scrubs; the LUKS-backed root pool is expanded manually rather than at boot; NixOS's default weekly TRIM timer is active.

### Nested virtualisation

- The host opts out of the Proxmox LXC server profile with `proxmoxLXC.enable = false` and declares itself physical with `host.device.isVirtual = false`; the rest comes from the shared server profile.
- `boot.kernelModules` loads `kvm-amd`, and `boot.extraModprobeConfig` sets `options kvm_amd nested=1`.
  Nested AMD-V virtualisation is required for the Proxmox VE guest to start its own KVM machines.
- `boot.kernelParams` sets `amd_iommu=on` and `iommu=pt`, and `boot.kernelModules` loads `vfio`, `vfio_iommu_type1` and `vfio_pci`, so PCIe devices such as a ZFS HBA can be passed through to the Proxmox VM.
- A `br0` Linux bridge owns the host LAN address and default route, with `lan0` as its only port.
  NetworkManager declarative profiles define `br0` and `lan0-port`, keeping the physical NIC MAC, DHCPv6 DUID and IAID, current lease, gateway, DNS and IPv6 configuration on the bridge.
  `settings.main.no-auto-default = "*"` stops NetworkManager creating a competing `Wired connection 1` before the profiles are loaded.
- `networking.vlans.eth1` maps the Proxmox SDN `cluster` VLAN onto `lan0`; a systemd `.link` rule matches the NIC MAC address
  from the facter report and renames it to `lan0` so the interface name is independent of PCI enumeration.
- `virtualisation.incus`, with the bundled `incus-ui-canonical` web UI, is the primary instance manager for containers and VMs.
  `virtualisation.libvirtd` with `qemu.swtpm`, SPICE USB redirection, `virtiofsd` and `virtio-win` is enabled alongside.
- PCIe passthrough cannot cross a nested hypervisor boundary, so guests that need passthrough are candidates for native NixOS virtualisation instead of the nested Proxmox VM.

### Incus

- `virtualisation.incus.preseed` declares platform configuration: `core.https_address = ":443"`, the `incusbr0`
  NAT bridge on `10.100.0.1/24` with IPv6 disabled, the `default` `zfs` storage pool sourced from `rpool/incus`,
  and the `default` profile with a root disk and `eth0` as a bridged NIC on `br0`.
  `incusbr0` remains available for instances that explicitly attach to it, but the `default` profile does not use it.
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
- `nix-pool` profile: shared local-overlay Nix store for unprivileged containers (see [Nix Pool](../../modules/nixos/server/nix_pool.md) and the [operator guide](../../guides/nix_pool_store.md)).
  `server.nixPool.enable = true` mounts an immutable `rpool/nix@base-*` snapshot as the lower layer, runs a CppNix 2.36.0 pool daemon with
  `local-overlay-store` over `rpool/nixpool`, and binds the merged store, DB and daemon socket read-only into containers.
  Containers built for this profile must enable `services.nixPoolClient.enable = true`; they do not run a local Nix daemon.
  `nix-pool-ctl create/publish/promote/pin` manage container toplevels and propagation; `nix-pool-base-snapshot`, `nix-pool-mount` and `nix-pool-daemon` are ordered before `incus.service`.
  `nix-pool-health.timer` exports `nix_pool_*` textfile metrics; alert rules `NixPoolDaemonDown`, `NixPoolOverlayUnmounted` and `NixPoolBaseSnapshotMissing` cover the pool.
  Pool GC is disabled by default and base refresh/GC require maintenance markers because container bind mounts do not follow overlay remounts.

## Secrets

### Declared secrets

| Secret key | Purpose |
| ---------- | ------- |
| `SSH_PRIVATE_KEY` | Host SSH private key |
| `NIX_POOL_SIGNING_KEY` | Nix signing key for paths built in the shared Incus Nix pool |
| `NIX_HOST_SIGNING_KEY` | Nix signing key for host closures published into the shared Incus Nix pool |
| `alloy/CA_CERT` | Alloy capture mTLS CA trust bundle |
| `alloy/SERVER_CERT` | Alloy capture server certificate chain |
| `alloy/SERVER_KEY` | Alloy capture server private key |

## References

- [Adding a New Host](../../development/adding_a_new_host.md)
- [Virtualisation](../../modules/nixos/core/virtualisation.md)
- [Monitoring](../../components/server_monitoring.md)
- [Monitoring Coordinator](../../hosts/server/nixmon.md)
