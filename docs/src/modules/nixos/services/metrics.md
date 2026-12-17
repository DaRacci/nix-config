# Metrics & Hacompanion - Metrics Collection & Home Assistant Integration

## Purpose

Home Assistant integration via `hacompanion` and NixOS upgrade heartbeat reporting.

Server hosts enable `hacompanion` by default through `hosts/server/shared/default.nix`; individual hosts can disable it with `services.metrics.hacompanion.enable = false`.
Their CPU, memory, load, and uptime metrics also come from Prometheus, and their NixOS build metadata comes from the `node_exporter` textfile collector.
Non-server hosts that need Home Assistant-only sensors such as webcam or CPU temperature use `hacompanion`.

## Entry Point

- **Main file**: [metrics.nix](../../../../../modules/nixos/services/metrics.nix)
- **Upstream**: [Hacompanion GitHub Repository](https://github.com/tobias-kuendig/hacompanion)

### Options

{{#include ../../../../generated/services-metrics-options.md}}

## Architecture / Services / Scope

- **Hacompanion** - Home Assistant companion daemon that publishes system sensors such as CPU, memory, storage and uptime to Home Assistant.
  It uses a generated TOML configuration file and loads the Home Assistant API token from `sops.secrets.HACOMPANION_ENV`.
- **`upgradeStatus`** - reports the NixOS upgrade state as idle, running, failed or dirty.
  When `upgradeStatus.uptimeKuma.enable` is set, it also sends heartbeat notifications to Uptime Kuma on successful upgrades.
  The Home Assistant upgrade-status sensor is only available when `hacompanion` is enabled.

## Secrets

- `HACOMPANION_ENV` - Home Assistant API token, declared in `hosts/secrets.yaml` and consumed via `EnvironmentFile`.
- `UPGRADE_STATUS_ID` - Uptime Kuma push monitor ID from the host-level `secrets.yaml`, required when `upgradeStatus.uptimeKuma.enable` is set.

## Operational Notes / Assumptions

- Hacompanion runs as a `DynamicUser` with its state in `/var/lib/hacompanion`.
- The `upgradeStatus` feature can integrate with Uptime Kuma to provide heartbeat notifications for successful system upgrades.
- The heartbeat unit runs the shared `wait-for-dns` probe first, so a push fired while the IO resolver restarts is delayed instead of failing.

### Usage Example

```nix
{ ... }: {
  services.metrics.hacompanion = {
    enable = true;
    sensor.cpu_temp.enable = true;
    sensor.memory.enable = true;
    storage.main = {
      name = "Main OS Drive";
      sensors.used = true;
    };
  };
}
```

## References

- [Hacompanion GitHub Repository](https://github.com/tobias-kuendig/hacompanion)
