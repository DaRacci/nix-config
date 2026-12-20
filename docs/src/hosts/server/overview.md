# Server Hosts

## Purpose

Documentation of the individual server host machines managed by this repository.

## Architecture / Services / Scope

### Entry Points

{{#include ../../../generated/hosts-server-index.md}}

### Configuration Structure

Host-specific configurations live in `hosts/server/{hostname}/default.nix`.
Services are gated per host via [flake allocations](../../modules/flake/allocations.md), so each service runs on exactly one host.

## Operational Notes / Assumptions

- Servers depend on the Database Coordinator for startup ordering, as described in [Service Guardian](../../components/service_guardian.md).
- Shared secrets for all server hosts are stored in the [shared file](../../../../hosts/server/secrets.yaml).

## References

- [Adding a New Host](../../development/adding_a_new_host.md)
