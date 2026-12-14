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
- The VPN config is provided as the sops binary secret `wg.conf`;
  rotating it restarts `wg.service` and `wg-tunnel.service`, so the namespace is rebuilt,
  every VPN-confined service stops with it, and WireGuard is reapplied inside the new namespace.
- Access to VPN-isolated apps is allowed from the LAN and the configured tailnet;
  see the [Tailscale module documentation](../../modules/nixos/services/tailscale.md) for the cluster's tailnet integration.
- Nixarr's generated VPN proxies listen only on this host's cluster address, set by `nixarr.vpn.proxyListenAddr`.
  `nixarr.vpn.proxyImpl = "socket-proxyd"` generates a `<service>-vpn` socket and `systemd-socket-proxyd` relay
  per UI instead of an nginx vhost.
- The namespace firewall DNATs cluster traffic to the namespace veth address (`vpnNamespaces.wg.namespaceAddressIPv6`),
  so every VPN-confined UI listens on IPv6: the \*arr apps natively,
  and `sabnzbd`, `transmission` and `shelfmark` because the nixarr module binds them to `::` whenever `vpn.enable` is set.
- Jellyfin stays outside the namespace and binds the addresses listed in `network.xml`.
  A `preStart` hook adds the cluster address to `LocalNetworkAddresses` when it is missing,
  so Jellyfin is reachable on `<host>.cluster` as well.

### Authentication

- An `arr-services` Kanidm OAuth2 context restricts the media apps to the `sysadmin` group on the Identity Coordinator.

## Secrets

### Declared secrets

| Secret key | Purpose |
| ----------- | ---------------------------------------- |
| `wireguard` | WireGuard VPN config in `wg.conf`, stored as a binary secret |

## Operational Notes / Assumptions

- VPN download services restart on failure and start once `wg.service` has created the namespace,
  which needs no network; `wg-tunnel.service` is the unit that waits for the network
  and retries until the VPN endpoint resolves.
- Hardware transcoding relies on the host exposing a working `/dev/dri` device.
- Media apps are exposed through the IO Coordinator reverse proxy.

## References

- [NixArr](https://github.com/rasmus-kirk/nixarr/)
- [IO Coordinator](../../hosts/server/nixio.md)
