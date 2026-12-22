# Shared Nix Store Pool

Operator runbook for the shared `local-overlay` Nix store that `server.nixPool` exposes to unprivileged Incus containers on `nixito`.

## Prerequisites

- ZFS root layout with `rpool/nix` at `/nix` and `rpool/nixpool` at `/var/lib/nixito/pool`.
- Incus enabled with the `nix-pool` profile in `virtualisation.incus.preseed.profiles`.
- SOPS secrets `NIX_POOL_SIGNING_KEY` and `NIX_HOST_SIGNING_KEY` in the host secret file, with matching public keys configured in `server.nixPool.signing`.
- A fresh install or a manually recreated Incus pool; preseed cannot change an existing `default` pool from `dir` to `zfs`.

## First boot

1. The LUKS container unlocks via TPM2/FIDO2/passphrase, then ZFS imports `rpool`.
1. `nix-pool-base-snapshot.service` creates `rpool/nix@base-bootstrap` if no `base-*` snapshot exists.
   It creates `/nix/store/.links` and `/nix/var/nix/{profiles,temproots,gcroots}` first because the read-only lower local store still opens those paths.
1. `nix-pool-base-mount.service` mounts the snapshot read-only at `/run/nixito/base/active/nix`.
1. `nix-pool-mount.service` mounts the overlay at `/run/nixito/pool/merged/nix/store`.
1. `nix-pool-daemon.service` starts the pool daemon and `incus.service` starts after it.

Check health:

```bash
systemctl status nix-pool-base-snapshot nix-pool-base-mount nix-pool-mount nix-pool-daemon
findmnt /run/nixito/base/active/nix
findmnt /run/nixito/pool/merged/nix/store
nix path-info --store unix:///var/lib/nixito/pool/state/daemon-socket/socket /nix/store/<toplevel> 2>/dev/null || true
nix --extra-experimental-features nix-command store info --store unix:///var/lib/nixito/pool/state/daemon-socket/socket 2>/dev/null || true
```

## Creating a container

The container must use a NixOS toplevel that has been built with `services.nixPoolClient.enable = true` (no local Nix daemon, `store = daemon`).
No container configurations exist in this repository yet; build or publish the toplevel first.

```bash
nix-pool-ctl create svc-foo /nix/store/<...>-nixos-system-svc-foo-<...>
incus exec svc-foo -- nix store info
incus exec svc-foo -- nix build nixpkgs#hello
```

The second build is visible to every other container using the `nix-pool` profile immediately because it lands in the shared upper layer.

Verify isolation:

```bash
incus exec svc-foo -- touch /nix/store/should-fail
incus exec svc-foo -- touch /var/lib/nixito/pool/upper/should-fail
```

Both writes must fail. The pool daemon must treat the container as an untrusted client; check its journal for the container's subuid rather than root.

## Publish and promote

- Publish a host closure into the pool (required for container toplevels and their dependencies):
  `nix-pool-ctl publish /nix/store/...`
- Promote a pool-built path into the host store (the host verifies the pool signature):
  `nix-pool-ctl promote /nix/store/...`
- Pin a container toplevel to prevent pool GC from removing it:
  `nix-pool-ctl pin svc-foo /nix/store/...`

## Base refresh (maintenance window)

A new host generation changes `/nix`; the pool's lower layer only changes when a new base snapshot is selected.
Because container bind mounts and the overlay do not follow a remount automatically:

1. Stop all containers using the `nix-pool` profile.
1. Create the maintenance marker: `touch /run/nixito/pool/maintenance`.
1. Run `nix-pool-ctl base-refresh`.
1. Verify `nix store info --store unix:///var/lib/nixito/pool/state/daemon-socket/socket` and `findmnt /run/nixito/base/active/nix`.
1. Restart the containers and verify their system profiles resolve.

The old `rpool/nix@base-*` snapshot remains held for rollback until you release and destroy it explicitly.
The pool upper layer is preserved across base refreshes.

## Garbage collection

Pool GC is disabled by default and only runs in a maintenance window because deleting a path present in both upper and lower triggers the overlay remount hook.

1. Stop all containers using the `nix-pool` profile.
1. `mkdir -p /run/nixito/pool/gc-maintenance`
1. Run `nix-pool-ctl gc` or enable `server.nixPool.gc.enable` and start `nix-pool-gc.service`.
1. Remove the marker after GC completes.

The remount hook refuses to run if `/run/nixito/pool/gc-maintenance` is missing.

## Backup and restore

Back up the pair atomically:

- Quiesce the pool daemon, checkpoint `/var/lib/nixito/pool/state/db/db.sqlite` with `PRAGMA wal_checkpoint(TRUNCATE)` and snapshot `rpool/nixpool@backup-<timestamp>`.
- Keep the active `rpool/nix@base-*` snapshot (and hold) that the pool uses.
- Send both with `zfs send` (recursive for `rpool/nix` snapshots as needed) to the backup target.

Restore order:

1. Restore `rpool/nix` and `rpool/nixpool` datasets/snapshots.
1. Restore the selected `rpool/nix@base-*` snapshot and write its name to `/var/lib/nixito/pool/state/base.active`.
1. Mount the base read-only, mount the overlay, start `nix-pool-daemon`, verify `nix store info`, then start Incus and containers.
1. Restore `rpool/incus` instances separately.

## Verification checklist

- `nix store info` works through the pool socket and from inside a container.
- A build inside container A is immediately visible in container B.
- Container root cannot write the merged store, upper layer, state directory or host `/run/secrets`.
- Host can `nix-pool-ctl promote` a pool-built path; an unsigned path is rejected by the host.
- `nix-pool-publish` signs and copies a host closure; pool accepts it only with the host public key.
- Base refresh and GC work only with the maintenance markers and correctly restart containers.
- VMs and the nested Proxmox VM never receive the `nix-pool` profile.
