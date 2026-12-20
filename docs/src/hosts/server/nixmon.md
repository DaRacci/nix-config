# NixMon - Monitoring

## Purpose

`nixmon` is the monitoring primary host for the cluster.
It runs the observability stack of metrics, logs, alerting, and dashboards.

## Entry Point

{{#include ../../../generated/entry-points/hosts-server-nixmon.md}}

## Architecture / Services / Scope

### Uptime Monitoring

- **Uptime Kuma**: Service status monitoring.

### Observability Stack

As the `monitoringPrimaryHost`, `nixmon` runs the collector services defined by the [Server Monitoring](../../components/server_monitoring.md).

## Operational Notes / Assumptions

- Grafana requires a matching `KANIDM/OAUTH2/GRAFANA_SECRET` in the Identity Coordinator's provisioning so the OAuth2 client works.
- Monitoring web UIs are exposed through the IO Coordinator reverse proxy.

## References

- [Server Monitoring](../../components/server_monitoring.md)
- [IO Coordinator](../../hosts/server/nixio.md)
