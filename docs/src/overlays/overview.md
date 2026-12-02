# Overlays Overview

## Purpose

Overlays allow us to extend or modify the standard `nixpkgs` collection.
We use them to add our custom packages, apply patches, or override package versions.

## Architecture / Services / Scope

### Entry Points

- `overlays/`: Directory containing individual overlay definitions.
- `overlays/default.nix`: The main entry point for the overlays.
  It composes additions (from `pkgs/` and external inputs) and modifications (overrides for upstream packages).

## Operational Notes / Assumptions

### Key Options/Knobs

Overlays themselves don't typically have "knobs," but they affect the available packages and their versions in the `pkgs` set.

### Notable Overrides

- **`kernelPackages.universal-pidff`**: Pinned to upstream commit
  [`595c65bb`](https://github.com/JacKeTUs/universal-pidff/commit/595c65bb23ad824cb6d8dedb1d74123f622de1cc) from `main`.
  Provides a newer force-feedback kernel module driver than the version bundled in the current nixpkgs release.
- **`discord`**: Overridden to enable OpenASAR and Vencord.
- **`hermes-agent`**: Rebuilt from the Hermes flake against our `pkgs`, with `pm-packages` handed the default `patchelf` 0.15.2.
  Its upstream patch targets a 0.19.2 regression that 0.15.2 predates, so the patch is skipped.
- **`fastembed-hermes`**: Overrides `fastembed` from `pkgs.hermes-agent.python.pkgs` to strip Python deps already bundled
  in the Hermes sealed uv2nix environment (e.g. `snowballstemmer`).
  Avoids plugin/core package collision checks during Hermes plugin builds like `nixai`.
  Taking the package from the interpreter `hermes-agent` itself was built with keeps the plugin builds on the same Python version as Hermes.
- **`pyprland`**: Fixes pyprland 3.4.6 to work with the Hyprland 0.57 workspace-address.
  Hyprland moved the addressable workspace identifier to `address` and left the display name in `name`.
  Without the fix, a numbered workspace with a `default_name` is recreated as a phantom named workspace,
  which pulls focus off the current workspace when a scratchpad is shown.

### Common Workflows

- **Adding an Overlay**: Create a new `.nix` file in the `overlays/` directory.
- **Applying an Overlay**: Overlays are typically applied in the `flake.nix` configuration for NixOS or Home-Manager.
