# NixDb - Database & Administration

## Purpose

NixDb is the dedicated database host for the server fleet.
It owns all databases and their administrative tools.

This host coordinates with the [Service Guardian](../../components/service_guardian.md) to ensure that all database-dependent services on
other servers start only after the databases are reachable, and stop gracefully before the databases go offline.

## Entry Point

- **Main file**: [`hosts/server/nixdb/default.nix`](../../../../hosts/server/nixdb/default.nix)
- **Supporting file**: [`data/redis/mappings.json`](../../data.md)

## Architecture / Services / Scope

| Service | Module | Notes |
| ------------------ | --------------------------- | ------------------------------------------------------------ |
| PostgreSQL | `database/postgres.nix` | Primary Postgres instance; per-database rules for declaring cluster hosts |
| pgAdmin | Host-level config | Served behind Caddy reverse proxy on `nixio` |
| Redis | `database/redis.nix` | Redis instances, mappings from `data/redis/mappings.json` |
| PostgreSQL backups | `services.postgresqlBackup` | Daily zstd dumps |
| Service Guardian | `database/guardian.nix` | Coordinates startup/shutdown ordering for DB-dependent hosts |

### PostgreSQL

PostgreSQL is configured with JIT and the `system_stats` extension.
Authentication uses per-database `scram-sha-256` rules for the cluster addresses of hosts declaring `server.database.postgres`, plus loopback on this host, and `peer` for local socket connections.
The PostgreSQL port is opened only to those declaring hosts' cluster addresses.

### Redis

The module reads `data/redis/mappings.json`.
The Redis port is opened only to the cluster addresses of hosts declaring a Redis database.

### PostgreSQL Backups

Backups are enabled with:

- Compression: `zstd` at level 12
- Location: `/var/lib/postgresql/backup`
- Databases: Automatically derived from `services.postgresql.ensureDatabases`

## Secrets

### Declared secrets

| Secret key | Purpose |
| ---------------------------- | -------------------- |
| `PGADMIN_PASSWORD` | pgAdmin web login |
| `POSTGRES/POSTGRES_PASSWORD` | PostgreSQL superuser |

### Dynamic secrets: `fromAllServers`

The host file defines a `fromAllServers` helper that collects secrets from every other server configuration in the flake.
This is used to discover all `POSTGRES/*_PASSWORD` secrets from other servers' sops declarations and re-declare them on the Database Coordinator with:

- Owner/group remapped to `postgres` user/group
- `restartUnits` set to `postgresql.service`

This is the mechanism that lets PostgreSQL authenticate users from every server, each server declares its own DB password secret, and `nixdb` picks them all up centrally.
All postgres secrets MUST be declared both in the source host's `sopsFile` and in the Database Coordinator's own `secrets.yaml`.

### Redis mappings

`data/redis/mappings.json` is read by the Redis module.
It maps Redis database indices to application names.

## Operational Notes / Assumptions

- **Backup path choice**: Backups go to `/var/lib/postgresql/backup`.
  Ensure sufficient disk space for daily zstd-compressed dumps.
- **Firewall scope**: PostgreSQL and Redis ports are opened only to the cluster addresses of hosts that declare them.
  Guardian listener ports are opened only to the Database Coordinator.

## References

- [Database Module](../../modules/nixos/server/database.md) — module architecture and options
- [Service Guardian](../../components/service_guardian.md) — startup coordination / guardian details
- [IO Coordinator](../../hosts/server/nixio.md)
