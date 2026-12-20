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

`host.persistence.entries` is the read-only list of all persisted paths with `path`, `kind`, `backup`, `consistency` and the hook fields.
It is empty while `host.persistence.enable` is false.
The list is the input for the server backup policy resolution and for a backup runner.

### Impermanence boundary

The module passes only the impermanence fields of each entry to `environment.persistence`.
Backup metadata stays in `host.persistence` and never reaches the impermanence module.

### Home-manager users

`user.files.persistence` entries are passed to impermanence under `environment.persistence."/persist".users` and are not part of `host.persistence.entries`.

## Operational Notes / Assumptions

- A path shared with another mount is a single entry; do not declare a child path of an already persisted directory unless it is on a separate ZFS dataset, which the backup runner requires as its own entry.
- `consistency = "freeze"` freezes the path's dataset mountpoint with `fsfreeze` around the snapshot and unfreezes it on success or failure; it needs the path to be its own filesystem to be useful.

## References

- [Server Backup Policies](../server/backup.md)
- [Hardware Storage](default.md)
