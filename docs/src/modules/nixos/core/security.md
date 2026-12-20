# Security - Shared host security defaults

## Purpose

Enable baseline host security: `sudo-rs`, TPM2 support, Polkit, kernel protection flags, and open-file limits for users.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-core-security.md}}

### Options

{{#include ../../../../generated/core-security-options.md}}

## Architecture / Services / Scope

When enabled, module:

- enables `sudo-rs` in place of sudo, restricted to the wheel group,
- enables TPM2 and Polkit,
- enables kernel image protection while leaving `lockKernelModules` off,
- sets PAM and user systemd service open-file limits from `core.security.userLimit`, and
- raises `fs.file-max` to a multiple of `userLimit`.

## Operational Notes / Assumptions

- Module leaves `security.lockKernelModules = false` even while enabling other hardening defaults.
- `userLimit` affects both PAM sessions and user systemd services, keeping file descriptor limits aligned.

## 1Password Integration

The `core.hm-helper._1password` helper enables the system-level 1Password GUI and CLI when a Home Manager user declares them.
The GUI package is built with `polkitPolicyOwners`, which makes it a distinct derivation from the plain `pkgs._1password-gui`.
Home Manager references the system package, so the user profile does not install a second GUI copy.
Set `polkitPolicyOwners` explicitly when the GUI is not declared in Home Manager but the system package is still required.
