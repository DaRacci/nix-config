# Host Persistence

## Purpose

`host.persistence` binds the paths that must survive an impermanent root to `/persist` using impermanence.
Every entry also declares the backup policy that protects it and how a backup captures it.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-core-persistence.md}}

### Options

{{#include ../../../../generated/core-host-persistence-options.md}}

## Architecture / Services / Scope

### Entry fields

Each `files` or `directories` entry is an attribute set with the impermanence fields plus:

| Field | Type | Purpose |
| ----- | ---- | ------- |
| `backup` | policy name | Policy protecting the path; required, with no default |
| `consistency` | `snapshot`, `freeze` or `hook` | How a backup captures the path while the service runs |
| `stopServices` | list of unit names | Units stopped and started around a `hook` snapshot |
| `preSnapshot` | command or null | Command run before a `hook` snapshot |
| `postSnapshot` | command or null | Command run after a `hook` snapshot |
| `restoreGroup` | name or null | Paths that restore together from one point in time; see [Server Backup Policies](../server/backup.md#restore-groups) |
| `quota` | size string or null | ZFS `refquota` for the directory's dataset, for example `"2G"` |

`quota` only applies to directory entries on ZFS hosts.
It is ignored for `/var/lib/nixos` and `/var/log` and when `host.persistence.zfs.enable` is false.
Removing `quota` from an entry does not clear an existing `refquota`; clear it with `zfs set refquota=none`.

`backup` has no default on purpose.
Every persisted path has to name a policy, and `"none"` is the explicit choice for state that is kept only because recomputing or redownloading is expensive.
The available policy names come from `server.backup.policies` on server hosts.

`consistency = "hook"` requires `stopServices` or `preSnapshot`, and the other consistency modes must leave the hook options empty.

### Built-in paths

The module persists `/var/lib/systemd`, `/var/lib/nixos`, `/var/log`, `/etc/NetworkManager/system-connections`,
`/etc/machine-id` and `/etc/nix/id_rsa` with their own policy choices.
They are a separate built-in list that is prepended to `host.persistence.directories` and `host.persistence.files` when the module builds the impermanence configuration and `host.persistence.entries`.
The options themselves only hold what modules and hosts assign, so an assignment or `mkForce` cannot drop the built-in paths.

### Resolved entries

`host.persistence.entries` is the read-only list of all persisted paths with `path`, `kind`, `backup`, `consistency`, `restoreGroup` and the hook fields.
It is empty while `host.persistence.enable` is false.
The list is the input for the server backup policy resolution and for a backup runner.

### Impermanence boundary

The module passes only the impermanence fields of each entry to `environment.persistence`.
Backup metadata stays in `host.persistence` and never reaches the impermanence module.

### Home-manager users

`user.files.persistence` entries are passed to impermanence under `environment.persistence."/persist".users` and are not part of `host.persistence.entries`.

### ZFS datasets

On a ZFS host `host.persistence.zfs.enable` defaults to true and `host.persistence.zfs.dataset` defaults to `<pool>/persist`, where `<pool>` is `hardware.storage.root.zfs.poolName`.
`host-persistence-zfs.service` runs before `local-fs.target` and before the impermanence bind mounts.
For every persisted directory except `/var/lib/nixos` and `/var/log`, it creates the dataset `<host.persistence.zfs.dataset>/<directory>` and mounts it at `<host.persistence.root>/<directory>`, then applies `refquota` from the entry's `quota` option.
Missing parent datasets between `<host.persistence.zfs.dataset>` and the directory dataset are created with `mountpoint=none` and `canmount=off`, so the dataset name mirrors the directory path without mounting intermediate levels.
Home-manager user directories are not part of `host.persistence.entries` and do not get datasets.
The parent dataset mounted at `host.persistence.root` has to exist; a fresh install creates it from `hardware.storage.root.zfs`, while an existing pool needs it created once before persistence is enabled.
When the directory under the parent dataset already contains data, the service creates the dataset at `<mountpoint>.zfs-migration`, moves the entries into it, then switches the mountpoint.
An interrupted move resumes on the next run.
Directory entries are rejected when one is an ancestor of another, including the boot-critical directories, because the datasets would nest.
`/var/lib/nixos` stays in the parent dataset and `/var/log` is its own dataset from `hardware.storage.root.zfs` (`persist/var/log`); both are excluded from provisioning because impermanence binds them in initrd, before this service runs.
`files` entries stay in the dataset of the parent directory because ZFS datasets mount directories, not files.
The backup runner resolves each entry to its dataset through the longest matching mountpoint, so each directory is snapshotted and diffed on its own.

## Operational Notes / Assumptions

- A path shared with another mount is a single entry; one persisted directory cannot contain another.
- `consistency = "freeze"` freezes the path's dataset mountpoint with `fsfreeze` around the snapshot and unfreezes it on success or failure; it needs the path to be its own filesystem to be useful.

## References

- [Server Backup Policies](../server/backup.md)
- [Hardware Storage](default.md)
