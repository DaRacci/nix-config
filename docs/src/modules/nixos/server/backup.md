# Server Backup Policies

## Purpose

`server.backup` gives every `host.persistence` entry a named backup policy and resolves the per-host policy catalogue.
Service modules choose which policy protects their state; the host can override fields of a default policy or add a new policy.

## Entry Point

- **Main file**: `modules/nixos/server/backup.nix`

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

## Operational Notes / Assumptions

- The module only resolves and validates the policies.
  A seperate runner must then be enabled which reads `server.backup.entries`.
- `server.backup` defaults to enabled on every server host.
  Entries only exist while `host.persistence.enable` is true on the host.
- `host.persistence` entries require a `backup` value.
- Removing or renaming a path, restore group or policy does not run the old policy's cleanup, so its `@backup-<policy>-<group>-work` and `@backup-<policy>-<group>-baseline` snapshots remain until removed manually:
  list them with `zfs list -H -t snapshot -o name | grep '@backup-'` and remove each with `zfs destroy <dataset>@<snapshot>`.
- ZFS destroy failures on active snapshots raise and fail the group; a missing snapshot is treated as already clean.

## References

- [Host Persistence](../core/persistence.md)
- [Service Modules](default.md)
