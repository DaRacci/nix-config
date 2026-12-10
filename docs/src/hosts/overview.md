# Hosts Overview

## Purpose

This section covers configuration of individual host machines.
Repository uses automatic discovery system to manage hosts based on device type.

## Architecture / Services / Scope

### Entry Points

- `hosts/`: Root directory for all host configurations.
- `hosts/desktop/`: Configurations for desktop systems.
- `hosts/laptop/`: Configurations for laptop systems.
- `hosts/server/`: Configurations for server systems.
- `hosts/shared/`: Shared host configuration still used across multiple hosts.
- `hosts/secrets.yaml`: Root-level encrypted secrets for host configurations.

### Configuration Structure

Host-specific configurations live in `hosts/{device-type}/{hostname}/default.nix`.

Cross-host facts that hosts and modules share, such as network subnets, live in `data/` and are documented in [Shared Data](../data.md).

## Operational Notes / Assumptions

### Proxmox API host on nixmi

`nixmi` pins `pve.racci.dev` to `192.168.2.210` in `/etc/hosts`.
AdGuard on `nixio` normally serves that name.
Terragrunt reboots `nixio`, so resolving the endpoint through DNS would fail mid-apply.
The static entry keeps the Proxmox provider connected for the whole run.

### Common Workflows

- **Adding new host**: Create directory for host in appropriate device type category and add `default.nix`.
- **Modifying host**: Update `default.nix`, associated files in host directory, or relevant module under `modules/nixos/core/`.

______________________________________________________________________

### Decky Loader Lifecycle

When `jovian.decky-loader.enable = true` is set on host with `core.gaming.enable = true`,
[Decky Loader](https://github.com/SteamDeckHomebrew/decky-loader) is **not** started automatically at boot.
Instead it is managed in lock-step with Steam desktop application:

- **`modules/nixos/core/gaming.nix`** - overrides Jovian-provided `decky-loader.service` to remove
  it from `multi-user.target`, suppresses noisy `CSS_Loader` health-check log spam via `LogFilterPatterns`,
  and adds Polkit rule that permits only configured Steam user in active local session to start/stop system service without password prompt.
  All of this is behind `lib.mkIf (config.jovian.decky-loader.enable)` guard, so it is no-op on machines without Jovian.

- **Home-Manager shared module injected by `modules/nixos/core/gaming.nix`** -
  defines `decky-loader-steam-watch` systemd user service, active for duration of graphical session.
  It polls `~/.steam/steam.pid` every 3 seconds to detect Steam starting, then starts `decky-loader.service`,
  and uses `tail --pid` to block until Steam exits before stopping it again.
  Service is only enabled when `osConfig.jovian.decky-loader.enable` is true.

### Log filtering

`CSS_Loader` plugin health-checks Steam's internal web interface on port 8080 every few seconds.
When Steam is not running these produce continuous journal noise of form:

```text
[CSS_Loader] [FAIL] [css_browserhook.py:437] [Health Check] Cannot connect to host 127.0.0.1:8080 ...
```

This is suppressed with the following `LogFilterPatterns` entry on the service, which requires systemd 255 or newer:

```text
LogFilterPatterns = "~\\[CSS_Loader\\].*\\[Health Check\\].*Cannot connect";
```

## References

- [Adding a New Host](../development/adding_a_new_host.md)
