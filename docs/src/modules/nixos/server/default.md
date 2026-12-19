# Server Module

The Server module provides a cluster-aware configuration for server hosts in the flake.
It must be explicitly enabled using the `server.enable` option.

## Purpose

The primary purpose of this module is to establish a shared environment for servers in the cluster,
defining coordinator nodes for discrete roles such as IO, monitoring, database, storage and identity
and providing helper functions for inter-server communication and attribute collection.

## Entry Point

- **Main file**: [default.nix](../../../../../modules/nixos/server/default.nix)

### Options

{{#include ../../../../generated/server-options.md}}

## Architecture / Services / Scope

### Special Options and Behaviours

The main configuration entry point is `server.enable`.
Once enabled, it sets up the server-specific baseline:

- **Journald Persistence**: Configured with a 7-day retention period, 256MB total max disk usage, and 512MB keep-free threshold.
  Per-file size is set to 32MB, one eighth of the 256MB maximum, to allow proper log rotation with about 7 archived files.
  All limits are defined as `let` variables in the module for consistency between the daemon config and the activation vacuum script.
  The activation script runs `journalctl --vacuum` on every deploy to immediately enforce the limits on existing logs.
- **`dix` Availability**: Adds `pkgs.dix` to `environment.systemPackages`,
  because `nh` calls it to report the changes between generations when it activates a remote host.
- **`server.ioPrimaryHost`**: Specifies the hostname of the IO Coordinator.
  This host operates the reverse proxy for handling incoming traffic and manages IO-level coordination.
  This option is typically set on the coordinator host and used by other servers in the cluster for synchronisation.
- **`server.monitoringPrimaryHost`**: Specifies the hostname of the Monitoring Coordinator.
  This host runs Prometheus, Loki, Grafana, and Alertmanager for centralised observability across the cluster.
- **`server.databasePrimaryHost`**: Specifies the hostname of the Database Coordinator.
  This host runs primary database instances for centralised data persistence across the cluster.
- **`server.storagePrimaryHost`**: Specifies the hostname of the Storage Coordinator.
  This host runs primary file and block storage services for centralised data serving across the cluster.
- **`server.authPrimaryHost`**: Specifies the hostname of the Identity Coordinator.
  This host runs primary authentication and authorisation services for centralised identity management across the cluster.

### Example Usage

To use the server module, it must be explicitly enabled in the host configuration.

```nix
# hosts/server/nixmon/default.nix
{
  server = {
    enable = true;
    # Set to the hostname of the cluster's coordinator node
    ioPrimaryHost = "nixio";
  };
}
```

## Operational Notes / Assumptions

### Primary-Host Helpers

The generic helpers take a `primaryHost` argument — typically the value of a primary-host option such as
`config.server.databasePrimaryHost` — and are exported to submodules through `importModule`:

- **`isPrimaryHost primaryHost value`**: Returns `true` if `value` matches `primaryHost`.
  Accepts either a raw hostname string or an attrset with a `host.name` attribute.
- **`isThisPrimaryHost primaryHost`**: Shorthand for `isPrimaryHost primaryHost config`,
  which checks whether the current host is the primary host for that role.
- **`getPrimaryHostConfig primaryHost`**: Returns the NixOS configuration of the primary host,
  or `null` when `primaryHost` is unset or not in `self.nixosConfigurations`.
  On the primary host itself this is `config`; on every other host it is fetched from `self.nixosConfigurations`.
- **`getPrimaryHostAttr primaryHost attrPath`**: Returns one attribute, given as a dot-separated path,
  from `getPrimaryHostConfig primaryHost`, or `null` when the host or path is absent.
- **`getOthersWhereExcept primaryHost func`**: Returns the hostnames of the servers where `func` returns `true`, excluding the given primary host.
  Useful for discovering non-primary nodes that match certain criteria.

The IO helpers below are role-specific wrappers that bind these generic helpers to `server.ioPrimaryHost`:

- **`isIOPrimaryHost value`**: Returns `true` if `value` matches `server.ioPrimaryHost`.
- **`isThisIOPrimaryHost`**: Shorthand for `isIOPrimaryHost config`, which checks whether the current host is the IO Coordinator.
- **`primaryIOHostConfig`**: The NixOS configuration of the IO Coordinator.
- **`getIOPrimaryHostAttr attrPath`**: Returns one attribute from `primaryIOHostConfig`.
- **`getOthersWhere func`**: Returns the hostnames of the servers where `func` returns `true`, excluding the IO Coordinator.

The monitoring pair is the equivalent check bound to `server.monitoringPrimaryHost`, still implemented inline rather than delegating to the generic helpers:

- **`isMonitoringPrimaryHost value`** and **`isThisMonitoringPrimaryHost`**.

### Server Attribute Collection

- This module provides many helper functions that are used by submodules to gather configuration data from other servers in the cluster.
- These helpers allow for dynamic configuration based on the state of other cluster nodes, such as building a global dashboard or a reverse proxy configuration.
- The IO Coordinator is a critical component of the cluster, as many services, such as Dashy or shared ingress, rely on it as the central point of coordination.

## References

- [IO Coordinator](../../../hosts/server/nixio.md)
- [Monitoring Coordinator](../../../hosts/server/nixmon.md)
