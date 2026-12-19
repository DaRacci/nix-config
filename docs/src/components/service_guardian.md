# Service Guardian - Database Availability System

## Purpose

The Service Guardian controls when database-dependent services start and stop relative to the databases on the Database Coordinator.

## Entry Point

- **Main file**: [`modules/nixos/server/database/guardian.nix`](../../../modules/nixos/server/database/guardian.nix)

## Architecture / Services / Scope

The module derives the topology and maps it onto `services.service-guardian`:

- **Listeners** run on every non-primary server that declares PostgreSQL or Redis databases.
  `services.service-guardian.server` produces `service-guardian.service`, owns `db-databases.target`,
  and accepts the client common names in `server.database.guardian.allowedClientCommonNames`.
- **The coordinator** runs on `config.server.databasePrimaryHost`.
  `services.service-guardian.client` produces `service-guardian-coordinator.service` and its reconcile timer,
  and dials every listener as `<host>.${data.network.cluster.domain}`.
- `server.database.dependentServices` is passed to the target's `upholds` and `requiredBy`.
- The coordinator is bound to `postgresql.service` and `redis.service`, so stopping either database drains the listeners before the databases go down.

### Coordinator References

The coordinator role runs on the [Database Coordinator](../hosts/server/nixdb.md), which hosts the database engines and drives listener availability.

## Secrets

Certificate material is stored as binary SOPS files under `hosts/server/<host>/service-guardian-tls/`.

| Secret key | Restart unit | Purpose |
| ------------------------- | -------------------------------------------------------------------------------- | --------------------------------------------------- |
| `service-guardian/CA_CERT` | `service-guardian.service` on listeners, `service-guardian-coordinator.service` on the coordinator | Intermediate CA used as the trust store |
| `service-guardian/SERVER_CERT` | `service-guardian.service` | Listener leaf and intermediate chain |
| `service-guardian/SERVER_KEY` | `service-guardian.service` | Listener leaf private key |
| `service-guardian/CLIENT_CERT` | `service-guardian-coordinator.service` | Coordinator leaf and intermediate chain |
| `service-guardian/CLIENT_KEY` | `service-guardian-coordinator.service` | Coordinator leaf private key |

The client common name and the intermediate CA keep their historical `db-guardian` names; the paths, secret keys, script and unit names use Service Guardian.

### Provisioning certificates

`provision-service-guardian-certs` issues the listener and coordinator leaves from the Service Guardian intermediate
and SOPS-encrypts them into `hosts/server/<host>/service-guardian-tls/`.
The intermediate is read from a KeePassXC vault; its private key is streamed into memory and never written to disk.

```bash
provision-service-guardian-certs --vault /path/to/fleet.kdbx
```

Hosts and the coordinator are derived from the flake.
Every non-primary server with PostgreSQL or Redis receives `CA_CERT`, `SERVER_CERT`, and `SERVER_KEY`,
while the coordinator receives `CA_CERT`, `CLIENT_CERT`, and `CLIENT_KEY`.
Pass host names to restrict the set, `--skip-client` to leave the coordinator certificate alone, or `--force` to rotate.

Create the intermediate first with `provision-intermediate-ca`, as described in [Internal mTLS CA](../security/internal_mtls_ca.md).

## Operational Notes / Assumptions

- **Port**: `9876` is opened to `config.server.databasePrimaryHost` through `server.network.openPortsForSources`.
- **Dependent services**: `server.database.dependentServices` is populated from the systemd services declared under `server.database.postgres` or `server.database.redis`.

For protocol errors, certificate failures, allowlist behaviour and unit details,
see the [upstream documentation](https://codeberg.org/Racci/systemd-service-guardian).

## References

- [Database Coordinator](../hosts/server/nixdb.md)
- [Internal mTLS CA](../security/internal_mtls_ca.md)
- [Server Database](../modules/nixos/server/database.md)
- [`systemd-service-guardian` upstream documentation](https://codeberg.org/Racci/systemd-service-guardian)
