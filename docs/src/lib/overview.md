# Lib Overview

## Purpose

The `lib` directory contains custom Nix functions and builders used throughout the repository to simplify configuration and reduce duplication.

## Architecture / Services / Scope

### Entry Points

{{#include ../../generated/lib-index.md}}

## Operational Notes / Assumptions

### Key Options/Knobs

The functions in `lib` take various arguments depending on their purpose.
Builders typically take parameters for hostnames, user names, and modules.

`lib/builders/default.nix` owns the single nixpkgs import used by every system, home, and package set.
Its `config` sets `allowUnfree`, `permittedInsecurePackages`, CUDA/ROCm support,
and the `problems.handlers` entries that downgrade known-broken packages from an evaluation error to a warning.

### Common Workflows

- **Using a Lib Function**: Access functions via `outputs.lib.<functionName>` or by importing the relevant file.
- **Creating a Builder**: Add new builder logic to `lib/builders/`.
