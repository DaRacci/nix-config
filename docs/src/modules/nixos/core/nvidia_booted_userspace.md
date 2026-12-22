# NVIDIA Booted Userspace

Pins NVIDIA-scoped graphics packages, CLI tools, and CDI mounts to the booted driver generation between a driver-changing switch and reboot.

## Purpose

A driver update changes the configured NVIDIA userspace while the running kernel keeps the booted NVIDIA module until reboot.
NVIDIA userspace refuses to operate against a module with a different version, so new processes fail with a driver/library mismatch.
This module keeps NVIDIA packages on the booted generation while Mesa and other graphics packages continue to follow the current generation.

## Entry Point

- **Main file**: [`modules/nixos/core/hardware/nvidia-booted-userspace.nix`](../../../../../modules/nixos/core/hardware/nvidia-booted-userspace.nix)
- **Scripts**: [`pkgs/scripts/nvidia-booted-userspace`](../../../../../pkgs/scripts/nvidia-booted-userspace)

### Options

{{#include ../../../../generated/core-hardware-nvidia-booted-userspace-options.md}}

## Architecture / Services / Scope

The module enables itself from `hardware.graphics.nvidiaBootedUserspace.enable`, which defaults to `config.hardware.graphics.hasNvidia`.
Each system generation gains a full `graphics-drivers` environment, a `graphics-drivers-base` environment that excludes packages whose name starts with `nvidia`, `nvidia-pinned-64` and `nvidia-pinned-32` package links, and the NVIDIA bin and settings links.

The stock `graphics-driver` tmpfiles setting is removed and `system.activationScripts.bootedGraphicsDrivers` selects the active graphics source.
When the loaded kernel module matches the installed NVIDIA driver, `/run/opengl-driver`, `/run/opengl-driver-32`, `/run/nvidia-booted-bin`, and `/run/nvidia-booted-settings` point at the current generation, so Mesa and all `extraPackages` upgrade normally.
When the loaded module differs from the installed driver, activation builds a runtime directory under `/run/nvidia-booted-graphics.*` from the current `graphics-drivers-base` environment and overlays the booted NVIDIA-scoped package outputs, then points `/run/opengl-driver` and `/run/opengl-driver-32` at those merged trees.
Legacy generations without the pinned package directories fall back to the full booted graphics environment until reboot.
The activation script also warns when the installed NVIDIA driver version differs from the loaded kernel module.

`environment.systemPackages` gets high-priority wrappers for `nvidia-cuda-mps-control`, `nvidia-cuda-mps-server`, `nvidia-debugdump`, `nvidia-powerd`, `nvidia-smi`, and `nvidia-settings`.
Each wrapper executes the binary from the active NVIDIA generation because the upstream binaries carry a RUNPATH into their own generation's library output.

When `hardware.nvidia-container-toolkit.enable` is true, the module replaces the toolkit mounts with active runtime paths and overrides the CDI generator to verify the loaded module against `/run/opengl-driver/lib/libnvidia-ml.so.1`.
The generator searches `/run/opengl-driver/lib`, mounts every active NVIDIA-scoped package output into containers, and writes the specification atomically with mode `0644`.
The CDI service restarts when the NVIDIA package changes.

`systemd.services.nvidia-booted-userspace-guard` runs after `systemd-tmpfiles-resetup.service` and exits without action when the NVIDIA module is not loaded.
When the loaded module version differs from the active NVML library, it reapplies the activation selection and fails if the mismatch remains.

## Operational Notes / Assumptions

- Driver generation changes still call for a reboot; the module only protects the window between switch and reboot.
- Mesa and non-NVIDIA `extraPackages` upgrade during that window; NVIDIA-scoped packages remain on the booted generation.
- The first switch from a generation without `nvidia-pinned-64` and `nvidia-pinned-32` falls back to the full booted graphics environment for that switch.
- Custom `hardware.nvidia-container-toolkit.mounts` values are replaced while the module is active.
- The module depends on the upstream `systemd.tmpfiles.settings.graphics-driver` attribute name and the pinned nixpkgs CDI generator signature; the guard and a build of the affected host catch drift.

## References

The activation-time pinning, NVIDIA CLI wrappers, and booted graphics fallback build on [kaito4681/nix-config pull request 1](https://github.com/kaito4681/nix-config/pull/1), [dzervas/dotfiles nvidia-booted-userspace.nix](https://github.com/dzervas/dotfiles/blob/main/hardware/components/nvidia-booted-userspace.nix), and [tomkoreny/home nvidia-driver-match](https://github.com/tomkoreny/home/blob/main/modules/nixos/nvidia-driver-match/default.nix).
The split between current non-NVIDIA graphics packages and booted NVIDIA packages was developed for this repository with context from the [NixOS/nixpkgs NVIDIA userspace driver mismatch issue](https://github.com/NixOS/nixpkgs/issues/255070).
