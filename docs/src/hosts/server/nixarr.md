# NixArr - Media Management

## Purpose

`nixarr` is the media management host for the fleet.
All downloading happens through a VPN tunnel so P2P traffic is isolated.

## Entry Point

- **Main file**: [`hosts/server/nixarr/default.nix`](../../../../hosts/server/nixarr/default.nix)

## Architecture / Services / Scope

### Playback

- **Jellyfin**: Media server with hardware-accelerated VA-API transcoding through `/dev/dri/renderD128`,
  hardware encoding for HEVC and hardware decoding for AV1/H.264/HEVC/VP9.

### Media Management

| App | Role |
| ------------ | -------------------------------------------- |
| Radarr | Movie management |
| Sonarr | TV series management |
| Prowlarr | Indexer management for the whole stack |
| Lidarr | Music management |
| Readarr | Book management |
| Bazarr | Subtitle management |
| Transmission | BitTorrent downloader with Flood UI and cross-seed |
| Sabnzbd | Usenet downloader |
| Seerr | User-facing media request portal |

### Networking / VPN

- All downloading apps run inside the WireGuard VPN namespace set by `vpnNamespaces.wg`
  so P2P/usenet traffic egresses through the VPN rather than the host's normal connection.
- The VPN config is provided as the sops binary secret `wg.conf`, which restarts `wg.service` when rotated.
- Access to VPN-isolated apps is allowed from the LAN and the configured tailnet;
  see the [Tailscale module documentation](../../modules/nixos/services/tailscale.md) for the cluster's tailnet integration.
- Nixarr's generated nginx proxies listen only on this host's cluster address, set by `nixarr.vpn.proxyListenAddr`,
  so the IO Coordinator reaches them over `<host>.cluster`.
- The namespace firewall DNATs cluster traffic to the namespace veth address (`vpnNamespaces.wg.namespaceAddressIPv6`),
  so every VPN-confined UI listens on IPv6: the \*arr apps natively,
  and `sabnzbd`, `transmission` and `shelfmark` through explicit `::` overrides.
  Transmission's RPC whitelist and sabnzbd's local ranges do not match IPv6 peers,
  so the namespace firewall is the access boundary for those two.
- Jellyfin stays outside the namespace and only binds the LAN address,
  so `jellyfin-cluster.socket` relays its cluster address to the loopback listener with `systemd-socket-proxyd`.

### Authentication

- An `arr-services` Kanidm OAuth2 context restricts the media apps to the `sysadmin` group on the Identity Coordinator.

## Secrets

### Declared secrets

| Secret key | Purpose |
| ----------- | ---------------------------------------- |
| `wireguard` | WireGuard VPN config in `wg.conf`, stored as a binary secret |

## Operational Notes / Assumptions

- VPN download services restart on failure and wait for `wg.service` to come up before starting,
  so they don't fail during early boot when networking isn't ready.
- Hardware transcoding relies on the host exposing a working `/dev/dri` device.
- Media apps are exposed through the IO Coordinator reverse proxy.

## References

- [NixArr](https://github.com/rasmus-kirk/nixarr/)
- [IO Coordinator](../../hosts/server/nixio.md)
