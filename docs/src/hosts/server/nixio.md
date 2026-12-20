# NixIO - Ingress Host

## Purpose

NixIO serves as the cluster's primary ingress and network gateway.
It handles all external traffic routing, VPN tunnelling, DNS filtering, and dashboard aggregation for the server fleet.

## Entry Point

{{#include ../../../generated/entry-points/hosts-server-nixio.md}}

## Architecture / Services / Scope

### Services

| Service | Module / Path | Role |
| -------------------- | ---------------------------------- | --------------------------------------------------------------------- |
| **Caddy** | `hosts/server/nixio/proxy.nix` | Reverse-proxy and TLS termination for all cluster services |
| **Tailscale Tunnel** | `hosts/server/nixio/tunnel/` | Mesh VPN connectivity, subnet routing, and ingress via Tailscale tags |
| **Dashy Dashboard** | `hosts/server/nixio/dashboard.nix` | Aggregated service dashboard displayed on the IO Coordinator |
| **AdGuard Home** | `hosts/server/nixio/adguard.nix` | Local DNS filtering and ad-blocking for the home network |
| **MinIO** | `hosts/server/nixio/storage.nix` | S3-compatible object storage for cluster services |
| **Network Config** | `default.nix` | IPv4 and IPv6 forwarding and the tailnet ingress tag; subnets come from [Shared Data](../../data.md) |

## Operational Notes / Assumptions

- This host is expected to have stable upstream network access plus reachability to the cluster LAN and tailnet,
  because ingress, DNS, and tunnel traffic all terminate here.
- Caddy terminates public TLS for cluster services, while some backends also use separate internal TLS or mTLS;
  certificate trust and backend server names must stay aligned with those upstream services.
- Reverse-proxied services remain individually responsible for their own authn/authz.
  Publishing a route here does not replace service-level access controls.
- MinIO is built from the `nixpkgs-minio` input pinned to a revision from before nixpkgs removed the package and module.
  The MinIO service definition in `hosts/server/nixio/storage.nix` lasts until storage moves to SeaweedFS.
- AdGuard binds DNS on `::` only: it maps the wildcard IPv4 bind onto the same dual-stack socket,
  so listing `0.0.0.0` as well doubles every listener and makes the DoT listener fail on `:853`.

## References

- [Server Proxy Module](../../modules/nixos/server/proxy.md)
- [Tailscale Module](../../modules/nixos/services/tailscale.md)
- [Server Hosts Overview](overview.md)
- [Hosts Overview](../overview.md)
