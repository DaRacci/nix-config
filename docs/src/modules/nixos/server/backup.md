# Server Backup Policies

## Purpose

`server.backup` gives every `host.persistence` entry a named backup policy and resolves the per-host policy catalogue.
Service modules choose which policy protects their state; the host can override fields of a default policy or add a new policy.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-server-backup.md}}

### Options

{{#include ../../../../generated/server-backup-options.md}}

## Architecture / Services / Scope

### Default policies

| Policy | Schedule | Retention |
| ------ | -------- | --------- |
| `critical` | hourly | 48 hourly, 30 daily, 12 monthly |
| `standard` | daily | 14 daily, 8 weekly, 6 monthly |
| `bulk` | weekly | 4 weekly, 3 monthly |
| `none` | disabled | not backed up |

`none` is the policy for state that is kept only because recomputing or redownloading it is expensive.
A path with `backup = "none"` is still persisted, but no backup is taken.

A policy is an attribute set with `enable`, `schedule` and `keep.hourly`, `keep.daily`, `keep.weekly` and `keep.monthly`.
The schedule is a systemd calendar expression.
Named defaults carry the retention counts above; a custom policy defaults every unspecified `keep` count to `0`.
Policy names must start and end with a letter or digit and may contain letters, digits, underscores and dashes.
The name `prune` is reserved for the `backup-prune` unit.

### Declaring a path

A persistence entry names its policy and, when needed, how the snapshot must be taken:

```nix
host.persistence.directories = [
  {
    directory = "/var/lib/kanidm";
    backup = "critical";
  }
  {
    directory = "/var/lib/app";
    backup = "standard";
    consistency = "hook";
    stopServices = [ "app.service" ];
  }
  {
    directory = "/var/cache/kanidm";
    backup = "none";
  }
];
```

`consistency` has three modes:

- `snapshot` takes a crash-consistent snapshot while the service runs.
  SQLite databases in WAL mode and most file-based state survive this.
- `freeze` runs `fsfreeze` on the dataset mountpoint before the snapshot and unfreezes it after, including when the snapshot fails.
  This requires the path to live on its own volume so the freeze does not block other services.
- `hook` stops `stopServices`, runs `preSnapshot`, takes the snapshot, then runs `postSnapshot` and starts the services again.
  `postSnapshot` always runs once `preSnapshot` started.

### Restore groups

`restoreGroup` names paths that must be restored from the same point in time.
Paths in one group are captured in one atomic ZFS multi-dataset snapshot and must share a backup policy.
A child ZFS dataset mounted below a persisted path must be declared as its own entry; otherwise the parent snapshot does not include it and the run fails.
Restore group names are slugged for snapshot names, staging paths and the `group:` tag: characters outside `[A-Za-z0-9_-]` become `_` and leading or trailing `_` are stripped.
Two group names that slug to the same value fail the run.

```nix
host.persistence.directories = [
  {
    directory = "/var/lib/example/data";
    backup = "critical";
    restoreGroup = "example";
  }
  {
    directory = "/var/lib/example/keys";
    backup = "critical";
    restoreGroup = "example";
  }
];
```

### Host overrides

A host overrides a field of a default policy directly:

```nix
server.backup.policies.critical.keep.hourly = 72;
```

A host adds a policy by naming it:

```nix
server.backup.policies.archive = {
  schedule = "weekly";
  keep = {
    weekly = 8;
    monthly = 12;
  };
};
```

### Resolved entries

`server.backup.entries` is a read-only list of persisted paths on the host with their policy, consistency, hooks and restore group.
An entry that references a policy name not in `server.backup.policies` fails an assertion.

### Rustic runner

`server.backup.rustic.enable` generates a `backup-<policy>.service` and `backup-<policy>.timer` for every enabled policy that has entries.
Each run takes one ZFS snapshot per restore group across all of the group's datasets atomically, mounts it read-only under `server.backup.rustic.stagingRoot`, binds the snapshot paths
into a stable staging root at `/run/backup/<policy>/<group>/root/<path>`, backs them up with rustic and forgets old snapshots for that group.
A restore group is one rustic snapshot tagged `policy:<policy>` and `group:<group-key>`, where `group-key` is the slugged group name.
`zfs diff` between the group's previous baseline snapshot and the new snapshot skips the rustic run when no dataset in the group changed.
`consistency = "hook"` stops the listed services, runs `preSnapshot`, takes the snapshot, runs `postSnapshot` and starts the services again.
`consistency = "freeze"` freezes each dataset's mountpoint with `fsfreeze` around the atomic snapshot and unfreezes it before hooks finish or services restart.
The runner handles `SIGTERM` and `SIGINT` by unwinding its cleanup: unfreezing filesystems, running `postSnapshot`, restarting stopped services, unmounting staging mounts and removing work snapshots.
`server.backup.rustic.stagingRoot` must be a dedicated directory under `/run` or `/var/run`.
The runner writes `backup_last_success_timestamp_seconds` and `backup_last_run_duration_seconds` to `<server.monitoring.exporters.node.textfileDir>/backup-<policy>.prom` using a fresh `mkstemp` temporary file in a root-owned directory and a `0644` root-owned final file that `node_exporter` can read without owning the directory.

```nix
server.backup.rustic = {
  enable = true;
  repository = "s3:https://s3.us-west-004.backblazeb2.com/bucket-name";
  passwordSecret = "BACKUP/RUSTIC_PASSWORD";
  environmentSecrets = {
    AWS_ACCESS_KEY_ID = "BACKUP/AWS_ACCESS_KEY_ID";
    AWS_SECRET_ACCESS_KEY = "BACKUP/AWS_SECRET_ACCESS_KEY";
  };
};
```

The runner creates the repository with `rustic init` on the first backup run when `rustic cat config` reports no repository config.
A `backup-prune` run skips while the repository does not exist.
A `backup-prune` timer runs `rustic prune` on `server.backup.rustic.prune.schedule` with `--max-unused` and `--repack-cacheable-only`
from the policy options, defaulting to `unlimited` and true to avoid repacking egress.

Restore groups are listed with `rustic snapshots --filter-tags policy:<policy>` and restored with
`rustic restore <snapshot> <destination>` or `rustic restore <snapshot>:<path> <destination>`.

## Operational Notes / Assumptions

- The module resolves and validates policies and, when `server.backup.rustic.enable` is set, generates the rustic backup and prune units.
  The runner is `pkgs.backup-runner`; it executes one policy plan per invocation.
- `server.backup` defaults to enabled on every server host.
  Entries only exist while `host.persistence.enable` is true on the host and the rustic timers only exist while `server.backup.rustic.enable` is true.
- `host.persistence` entries require a `backup` value.
- Removing or renaming a path, restore group or policy does not run the old policy's cleanup, so its `@backup-<policy>-<group>-work` and `@backup-<policy>-<group>-baseline` snapshots remain until removed manually:
  list them with `zfs list -H -t snapshot -o name | grep '@backup-'` and remove each with `zfs destroy <dataset>@<snapshot>`.
- ZFS destroy failures on active snapshots raise and fail the group; a missing snapshot is treated as already clean.

## References

- [Host Persistence](../core/persistence.md)
- [Service Modules](default.md)
