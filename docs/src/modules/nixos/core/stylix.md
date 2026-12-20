# Stylix - Shared system theme defaults via Stylix

## Purpose

Apply a consistent dark theme across graphical hosts by importing Stylix and enabling dark Tokyo Night theming by default.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-core-stylix.md}}

### Options

{{#include ../../../../generated/core-stylix-options.md}}

## Architecture / Services / Scope

When enabled, module:

- imports `stylix`, skipped when the function argument `importExternals = false`,
- enables Stylix with dark polarity, and
- selects the Tokyo Night dark Base16 scheme from the `tinted-schemes` input.

## Operational Notes / Assumptions

- Intended for graphical, non-headless hosts; enabled by default there.
- Theme source comes from the `tinted-schemes` input.
- Stylix warns when its supported release differs from the NixOS and Home Manager releases in use, so the module disables that check while `nixpkgs-unstable` runs ahead of the release Stylix targets.
