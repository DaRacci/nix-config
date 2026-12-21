# Nix Pool

`server.nixPool` gives all unprivileged Incus containers one shared on-disk Nix store built with Nix's `local-overlay` store.
Containers mount the merged store read-only and talk to a single host-side pool daemon, they don't run their own daemon or keep copies of store paths.

## Architecture

### Store layers

| Layer | Location | Purpose |
| ----- | -------- | ------- |
| Lower | `rpool/nix@base-*` mounted read-only at `/run/nixito/base/active/nix` | Immutable snapshot of the host `/nix` store and Nix database |
| Upper/work | `/var/lib/nixito/pool/{upper,work}` | Shared writable layer for paths built or published into the pool |
| State/log | `/var/lib/nixito/pool/{state,log}` | Pool database, gcroots, socket and build logs |
| Merged store | `/run/nixito/pool/merged/nix/store` | Overlay mount exposed to containers at `/nix/store` |

The overlay is mounted with `lowerdir=/run/nixito/base/active/nix/store,upperdir=/var/lib/nixito/pool/upper,workdir=/var/lib/nixito/pool/work,index=off,metacopy=off,redirect_dir=off`.

The lower layer must stay immutable while mounted.
The module never modifies the host `/nix` dataset directly.
A new base snapshot is selected with `nix-pool-ctl base-refresh` in a maintenance window because the overlay and container bind mounts cannot follow a remount automatically.

### Pool daemon

The pool daemon runs CppNix (`pkgs.nixVersions.latest`, currently Nix 2.36.0) because Lix does not implement `local-overlay-store`.
The local-overlay settings are part of the store URL in `/etc/nixito/pool/nix.conf`: `lower-store`, `upper-layer`, `state`, `log`, `check-mount=true` and `remount-hook=...` are store parameters, not global Nix settings (putting `check-mount`/`remount-hook` outside the URL logs `unknown setting` and drops the remount hook).
`extra-experimental-features` enables `local-overlay-store` and `read-only-local-store`; the latter is required because the lower store URI uses `read-only=true`.
The host can stay on Lix while the pool daemon uses its own `NIX_CONF_DIR`, `NIX_STATE_DIR` and socket.

Trust settings:

- `trusted-users = root`
- `require-sigs = true`; the pool signs locally built paths with `NIX_POOL_SIGNING_KEY` and trusts the host public key plus binary cache keys.
- Containers are untrusted clients; they cannot create pool GC roots or import unsigned paths.
- The host trusts `server.nixPool.signing.poolPublicKey`, so `nix-pool-promote` can copy pool-built paths back into the host store.
- Host closures are signed with `NIX_HOST_SIGNING_KEY` before `nix-pool-publish` copies them into the pool.

### Incus wiring

The `nix-pool` Incus profile binds:

- `/run/nixito/pool/merged/nix/store` -> `/nix/store` (`readonly=true`, `shift=true`)
- `/var/lib/nixito/pool/state/db` -> `/nix/var/nix/db` (`readonly=true`, `shift=true`)
- `/var/lib/nixito/pool/state/daemon-socket` -> `/nix/var/nix/daemon-socket` (`readonly=true`, `shift=true`)

The profile forces `security.privileged=false` and `security.idmap.isolated=true`.
Never attach `nix-pool` to a VM or a privileged container; VMs should use the binary cache instead.
The module orders `incus.service` after `nix-pool-mount.service` and `nix-pool-daemon.service`.

### Container client module

`services.nixPoolClient.enable = true` configures a NixOS container as a client of the shared pool:

- sets `nix.settings.store = "daemon"` and `NIX_REMOTE=daemon`;
- disables the local `nix-daemon` service and socket;
- disables nix store management services like GC.

## Units and ordering

1. `nix-pool-base-snapshot.service` selects an existing `rpool/nix@base-*` snapshot or bootstraps `rpool/nix@base-bootstrap`
   by briefly stopping the host Nix daemon, checkpointing the SQLite WAL, snapshotting and holding the snapshot.
   It first creates `/nix/store/.links` and `/nix/var/nix/{profiles,temproots,gcroots}` because the lower local store
   opens read-only and still expects those directories to exist.
1. `nix-pool-base-mount.service` mounts the selected snapshot read-only at `/run/nixito/base/active/nix`.
1. `nix-pool-mount.service` mounts the shared overlay at `/run/nixito/pool/merged/nix/store`.
1. `nix-pool-daemon.service` starts CppNix's daemon on the local-overlay store.
1. `incus.service` starts after the pool mount and daemon.
1. `nix-pool-health.service` / `nix-pool-health.timer` write `nix_pool_*` metrics to the node exporter textfile collector.
1. `nix-pool-gc.service` / `nix-pool-gc.timer` are disabled by default.

## Options

| Option | Default | Description |
| ------ | ------- | ----------- |
| `server.nixPool.enable` | `false` | Enable the shared pool |
| `server.nixPool.package` | `pkgs.nixVersions.latest` | CppNix package supporting `local-overlay-store` |
| `server.nixPool.storeRoot` | `/run/nixito/pool/merged` | Merged store root |
| `server.nixPool.upperDir` | `/var/lib/nixito/pool/upper` | Shared overlay upper directory |
| `server.nixPool.workDir` | `/var/lib/nixito/pool/work` | Overlay work directory |
| `server.nixPool.stateDir` | `/var/lib/nixito/pool/state` | Pool state, DB, gcroots and socket |
| `server.nixPool.logDir` | `/var/lib/nixito/pool/log` | Pool build logs |
| `server.nixPool.lower.dataset` | `rpool/nix` | ZFS dataset snapshotted for the lower layer |
| `server.nixPool.lower.snapshotPrefix` | `base-` | Base snapshot prefix |
| `server.nixPool.lower.mountRoot` | `/run/nixito/base/active` | Stable mount root for the selected base |
| `server.nixPool.zfs.poolDataset` | `rpool/nixpool` | Dataset for upper/work/state/log |
| `server.nixPool.incus.profileName` | `nix-pool` | Incus profile name |
| `server.nixPool.signing.poolKeySecret` | `NIX_POOL_SIGNING_KEY` | SOPS secret for pool signing key |
| `server.nixPool.signing.poolPublicKey` | `""` | Pool public key trusted by the host |
| `server.nixPool.signing.hostKeySecret` | `null` | Optional SOPS secret for host signing key |
| `server.nixPool.signing.hostPublicKey` | `null` | Optional host public key trusted by the pool |
| `server.nixPool.gc.enable` | `false` | Enable pool GC timer |
| `server.nixPool.gc.schedule` | `Sun *-*-* 03:00:00` | Pool GC timer calendar |
| `server.nixPool.health.enable` | `true` | Export pool health textfile metrics |

## Package

The operator scripts live in `pkgs/nix-pool/`, not in the module:

- `default.nix` builds one `writeShellApplication` per script.
  It takes the pool paths, dataset, snapshot prefix, Incus profile, signing key path and tool packages as parameters,
  with defaults matching the `server.nixPool` option defaults.
  A generated config header plus `lib.sh` is prepended to each script body.

`pkgs/nix-pool-*` registers every binary with the default parameters.
The `server.nixPool` module builds an overridden derivation, passing the resolved option values and the host's ZFS,
Incus, Nix and systemd packages, and installs all resulting binaries in `environment.systemPackages`.

## Commands

- `nix-pool-ctl create <container> <toplevel>` — pin a container toplevel in host and pool gcroots, publish its closure into the pool,
  create an empty unprivileged container with `default` + `nix-pool` profiles, add the per-container profiles bind and start it.
- `nix-pool-ctl publish <path>...` — sign the closure with the host key and copy it into the pool.
- `nix-pool-ctl promote <path>...` — copy signed pool-built paths into the host store.
- `nix-pool-ctl pin <container> <toplevel>` — create host profile, host auto gcroot and pool gcroot.
- `nix-pool-ctl base-refresh` — maintenance-window base snapshot refresh.
- `nix-pool-ctl gc` — garbage collect the pool.

## Alerts

Prometheus alert rules add `NixPoolDaemonDown`, `NixPoolOverlayUnmounted`, and `NixPoolBaseSnapshotMissing` based on the textfile metrics.

## Limitations and notes

- The base snapshot service briefly stops the host Nix daemon on first boot to checkpoint the database consistently.
- The pool is a single shared failure domain; container builds are not persisted to host generations unless explicitly promoted, and must be pinned in pool gcroots.
