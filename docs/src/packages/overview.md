# Packages Overview

## Purpose

This section documents the custom packages defined in this repository.
These are packages that are either not available in `nixpkgs` or require custom builds.

## Architecture / Services / Scope

### Entry Points

{{#include ../../generated/packages-index.md}}

## Operational Notes / Assumptions

### Key Options/Knobs

Custom packages may expose different build options depending on their `derivation` definition.

### Common Workflows

- **Adding a Package**: Create a new directory in `pkgs/` with a `default.nix` file.
- **Using a Package**: Reference the package via `pkgs.<name>` if the `pkgs` overlay is active.
- **Package CI discovery**: The package build workflow enumerates package names lazily from `packages.<system>`
  and skips entries whose `meta.broken` evaluation fails or resolves to `true`, so one package that cannot be evaluated does not abort the entire build matrix.
