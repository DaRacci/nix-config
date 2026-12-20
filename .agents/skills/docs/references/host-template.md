# {Host Name} — {Short Description}

## Purpose

{Clear explanation of what this host does, its role in the broader system, and why it exists.}

## Entry Point

{{#include <path to root>/generated/entry-points/hosts-<host type>-<host name>.md}}

## Architecture / Services / Scope

{Detailed breakdown of the services running on this host, its architectural role, and its features. Use tables or lists for clarity.}

### Coordinator References

{If the host depends on or coordinates with other hosts, refer to them by their generic role name (e.g. "IO Coordinator", "Database Coordinator", "Identity Coordinator") rather than their hostname. Provide a link to the coordinator host page in the References section below.}

## Secrets

{Host secret tables are intentionally not maintained here.}
{Describe only non-obvious secret behaviour or provisioning that code cannot convey.}

## Operational Notes / Assumptions

{Caveats, specific startup ordering, hardcoded paths, expected environment, or how to operate/troubleshoot.}

## References

- [{Upstream reference or other relevant resource Title}](https://example.com)
- [IO Coordinator](../../hosts/server/nixio.md) {example coordinator link}
