# Flake Allocations - Cross-Host Cluster Configuration

## Purpose

The flake allocations module declares cluster-wide configuration options at the flake level.
Rather than configuring each NixOS system independently, allocations let you declare concerns like
which machines have accelerators, which server acts as the IO Coordinator,
and which servers act as distributed builders, all in a single place, and then propagate those values into every host configuration.

## Entry Point

- **Main file**: [`modules/flake/allocations.nix`](../../../../modules/flake/allocations.nix)
- **Supporting files**:
  - **Supporting file**: [`modules/flake/apply/system.nix`](../../../../modules/flake/apply/system.nix) - maps allocations onto NixOS options per system
  - **Supporting file**: [`modules/flake/apply/home-manager.nix`](../../../../modules/flake/apply/home-manager.nix) - Home-Manager apply placeholder
  - **Supporting file**: [`flake/nixos/flake-module.nix`](../../../../flake/nixos/flake-module.nix) - sets the server role values
    and declares the `allocations` flake output
  - **Supporting file**: [`flake/default.nix`](../../../../flake/default.nix) - routes that output through the `nixos` partition
  - **Supporting file**: [`lib/builders/default.nix`](../../../../lib/builders/default.nix) - builder that consumes allocations

## Architecture / Services / Scope

The allocation system has three layers:

1. **Option Definitions** in `modules/flake/allocations.nix` declare the available allocation options.
1. **Configuration** in `flake/nixos/flake-module.nix` sets the server role values, while `allocations.accelerators` defaults to GPU detection from each host's `facter.json`.
1. **Apply Modules** in `modules/flake/apply/` propagate allocation values into each NixOS or Home-Manager configuration via `specialArgs`.

### Data Flow

```mermaid
graph LR
    ALLOC["allocations.nix<br/>Define the options, their types and defaults"]
    FLAKE["flake-module.nix<br/>Set server role values and publish the allocations output"]
    APPLY["apply/system.nix<br/>Map each value onto a NixOS option through specialArgs"]
    ALLOC --> FLAKE --> APPLY
```

When a NixOS configuration is built, it receives the `allocations` attribute set and passes it as a `specialArgs` argument.
The apply module then conditionally maps those allocations to NixOS module options based on the host's device type.

### Allocation Options

{{#include ../../../generated/allocations-options.md}}

#### `allocations.accelerators`

Maps hostnames to their available hardware accelerators `cuda` and `rocm`.
Used by the builder system to configure `nixpkgs` with the correct `cudaSupport` / `rocmSupport` flags per host.
The default is derived from each host's `hosts/<type>/<host>/facter.json`: NVIDIA hardware gets `cuda`, AMD-only hardware gets `rocm`, and dual-GPU hosts prefer `cuda` because OpenMPI asserts against enabling both.
Hosts without a facter report have no entry, hosts whose report names no NVIDIA or AMD GPU have an entry mapped to an empty list, and the builder treats both as having no accelerators.
The builder reads `allocations.accelerators.${hostname}` and sets the corresponding nixpkgs config flags.

#### `allocations.hostTypes`

Read-only attribute set mapping device types to their hostnames.
Auto-populated from the host-discovery function, which scans the `hosts/` directory structure.

#### Server primary-host allocations

These options each designate a specific server as the coordinator for a cluster role (IO Coordinator,
Monitoring Coordinator, Database Coordinator, Storage Coordinator, Identity Coordinator).
The type of each is constrained to an enum of server hostnames, automatically derived from `hostTypes.server`.
Values flow through `apply/system.nix` into the corresponding `server.*` option on each server configuration:

- `allocations.server.ioPrimaryCoordinator` -> `server.ioPrimaryHost`, the IO Coordinator
- `allocations.server.monitoringPrimaryHost` -> `server.monitoringPrimaryHost`, the Monitoring Coordinator
- `allocations.server.databasePrimaryHost` -> `server.databasePrimaryHost`, the Database Coordinator
- `allocations.server.storagePrimaryHost` -> `server.storagePrimaryHost`, the Storage Coordinator
- `allocations.server.authPrimaryHost` -> `server.authPrimaryHost`, the Identity Coordinator

#### `allocations.server.distributedBuilders`

List of servers that act as remote builders for distributed builds.
Flows into `server.distributedBuilds.builders` on each server configuration.

### Apply Modules

The apply modules bridge flake-level allocations to per-system NixOS options.

`apply/system.nix` is imported during system construction.
It receives `allocations` and `deviceType` via `specialArgs` and maps the server allocations onto the corresponding `server.*` options.
It uses `optionalAttrs` to only apply server-specific options when `deviceType == "server"`, preventing errors on non-server systems.

`apply/home-manager.nix` is imported by the Home-Manager builder.
It is a no-op that reserves the apply stage for home-manager-level allocations.

### Flake Output

`flake/nixos/flake-module.nix` publishes its declared allocations as the `allocations` flake output, so a consumer
outside this flake can read the role assignments instead of restating them:

```bash
nix eval .#allocations --json
```

The output holds the declared `server` tree.
It does not hold the auto-detected `allocations.accelerators` or `allocations.hostTypes`, which the option module derives rather than takes from the declaration.

## References

- [IO Coordinator](../../hosts/server/nixio.md)
- [Monitoring Coordinator](../../hosts/server/nixmon.md)
