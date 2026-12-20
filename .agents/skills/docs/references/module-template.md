# {Module Name} — {Short Description}

## Purpose

{Clear explanation of what this module does, its role in the broader system, and why it exists.}

## Entry Point

{{#include <path to root>/generated/entry-points/modules-<module type>-<module path>.md}}

## Architecture / Services / Scope

{Detailed breakdown of the module's behavior, options, and how it integrates with the rest of the system. Use tables or lists for clarity.}

### Options

{For documented modules, you MUST use the build-time generated option fragment via `{{#include}}`.}

{{#include {relative path to generated options fragment}}}

{Use prose for special explanation, caveats, or examples rather than duplicating every option.}

### Coordinator References

{If the module depends on or coordinates with other hosts, refer to them by their generic role name (e.g. "IO Coordinator", "Database Coordinator", "Identity Coordinator") rather than their hostname. Provide a link to the coordinator host page in the References section below.}

## Secrets

{If applicable, include the build-time generated secret fragment.}

{{#include {relative path to generated sops fragment}}}

{Use prose only for secret purpose, rotation, or provisioning details}
{that static extraction cannot express.}

## Operational Notes / Assumptions

{Caveats, specific startup ordering, hardcoded paths, expected environment, or how to operate/troubleshoot.}

## References

- [{Upstream reference or other relevant resource Title}](https://example.com)
- [IO Coordinator](../../../hosts/server/nixio.md) {example coordinator link; set coordinator paths relative to target page}
