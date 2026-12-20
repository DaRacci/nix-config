# Remote Access - Optional remote desktop and game-streaming capabilities for desktop hosts

## Purpose

Expose the host remotely through two independent sub-features: Remote Desktop through xrdp for full desktop access over RDP,
and Streaming through Sunshine for low-latency game or desktop streaming.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-core-remote.md}}

### Options

{{#include ../../../../generated/core-remote-options.md}}

## Architecture / Services / Scope

| Sub-feature | Implementation | Purpose |
| -------------- | -------------- | ------------------------------------- |
| Remote Desktop | xrdp | Full desktop access over RDP |
| Streaming | Sunshine | Low-latency game or desktop streaming |

When `core.remote.enable = true`:

- `remoteDesktop.enable` turns on `services.xrdp`, sets `defaultWindowManager`, and opens firewall for RDP.
- `streaming.enable` turns on `services.sunshine`, opens firewall for TCP 47989, and sets `capSysAdmin = true`.
- Sunshine does not run continuously.
  A **socket-activated TCP proxy** on port 47989 starts Sunshine on-demand when a client connects.
- When the client disconnects and no new connection arrives for 5 minutes, the proxy exits and Sunshine stops.
- if Home Manager is present, streaming also persists `.config/sunshine` through shared Home Manager module.

### Hyprland Integration

When both `core.remote.streaming.enable` and `programs.hyprland.enable` are `true`, module additionally:

- sets `services.sunshine.settings.output_name`,
- adds two Sunshine application entries named `Shared Desktop` and `Exclusive Desktop`,
- creates headless output at login via Home Manager, and
- keeps `HEADLESS-1` disabled by default until Sunshine prep commands enable it.

#### Lua Mode Handling

If Home Manager Hyprland is in Lua mode, set by `wayland.windowManager.hyprland.configType = "lua"`, the shared module uses Lua-safe equivalents:

- **Startup hook**: `settings.on` with `hyprland.start` event triggers `hyprctl output create headless`.
- **Monitor rule**: `{ output = "HEADLESS-1"; disabled = true; }`
- **Screencopy permission**: routed through `wayland.windowManager.hyprland.custom-settings.permission.screenCopy`,
  which handles both Lua and `hyprlang` modes automatically.

| Application | Behaviour |
| --------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Shared Desktop** | Enables `HEADLESS-1` at client resolution and leaves physical monitors active. |
| **Exclusive Desktop** | Enables `HEADLESS-1`, saves active physical monitor state to `$XDG_STATE_HOME/hyprland-disabled-monitors-pre-sunshine.json`, disables those monitors, then restores them on disconnect. |

The socket proxy and Hyprland monitor helpers are shipped together in the shared `sunshine-tools` package
so Sunshine startup and prep/undo hooks reuse one tested implementation across hosts.

### On-Demand Activation & Idle Stop

Sunshine stays on its standard port family rooted at **TCP/UDP 47989-47990+**, with no port-family offset.
External inbound TCP **47989** is firewall-redirected to internal proxy port **48989**.
The proxy wakes Sunshine and forwards to `127.0.0.1:47989`.

| Stage | What happens |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Firewall redirect** | An `nftables` NAT prerouting chain named `sunshine-redirect4` or `sunshine-redirect6` redirects inbound TCP `:47989` to local `:48989`. An `extraInputRules` rule matching `ct original proto-dst 47989` allows only redirected traffic into `:48989`; `:48989` is not broadly exposed. |
| **Socket activation** | `sunshine-proxy.socket` listens on TCP `:48989`. First connection activates `sunshine-proxy.service`. |
| **Proxy start** | `sunshine-proxy.service` pulls in `sunshine.service` via systemd dependencies, then the packaged `sunshine-proxy-wrapper` helper polls until port 47989 is open and exec-s into `systemd-socket-proxyd` forwarding to `127.0.0.1:47989`. |
| **Active streaming** | Sunshine handles Moonlight/Sunshine client traffic on its standard port family. The proxy relays only the initial control connection transparently. Proxy `bindsTo` Sunshine, so if Sunshine crashes the proxy goes with it. |
| **Idle stop** | After 300s with no connection, `systemd-socket-proxyd` exits. Sunshine has `Restart=no` and `StopWhenUnneeded=true` with no remaining active referrer, so systemd stops it. |

#### Dependency Model

```mermaid
graph LR
    SOCKET["sunshine-proxy.socket<br/>:48989"]
    PROXY["sunshine-proxy.service"]
    SUNSHINE["sunshine.service<br/>:47989"]
    SOCKET -->|"activates"| PROXY
    PROXY -->|"bindsTo"| SUNSHINE
```

There is no cycle.
The proxy starts Sunshine and `bindsTo` it, so the proxy dies if Sunshine fails.
Sunshine uses `StopWhenUnneeded`, so it stops when the proxy exits.

#### Firewall Flow

```mermaid
graph TD
    CLIENT["External client<br/>TCP :47989"]
    LOCAL["Local port :48989"]
    SOCKET["sunshine-proxy.socket"]
    PROXY["sunshine-proxy.service"]
    SUNSHINE["sunshine.service<br/>:47989"]
    CLIENT -->|"nftables nat prerouting redirect"| LOCAL
    LOCAL -->|"ct original proto-dst 47989 match, accept in the nftables input chain"| SOCKET
    SOCKET --> PROXY
    PROXY --> SUNSHINE
```

Redirect covers only inbound network traffic.
Locally-originated traffic to `:47989`, for example from Moonlight running on the same machine, is unaffected.

## Operational Notes / Assumptions

- Two sub-features are independent.
  You can enable streaming without RDP, or RDP without streaming.
- Sunshine persistence and Hyprland settings are only added when Home Manager is present in system configuration.
- Hyprland-specific Sunshine application entries are only added when both streaming and Hyprland are enabled.

### Caveats

- **No LAN discovery while idle.**
  Sunshine needs to run for mDNS/SSDP advertisements to appear on LAN.
  While stopped and idle, clients will not auto-discover the host.
  Users must add the host manually by IP/hostname in Moonlight or use a previously-added host entry, because Moonlight remembers known hosts.
- **TCP wake only.**
  This proxy covers the control/initial TCP connection on 47989.
  Sunshine's UDP audio/video streams on the standard port range will only work after Sunshine runs.
  Since Sunshine sets up its UDP sockets itself after startup, no UDP wake is needed in practice, because the rendezvous happens over TCP first.
- **Delayed first connect.**
  The first TCP connection may stall ~1-2 seconds while Sunshine starts up.
  Moonlight clients retry or time out gracefully.
- **Firewall.**
  Sunshine opens its standard ports via `openFirewall`.
  The redirect only touches TCP 47989 for the wake path.
  No per-host port offset applies; all media and data ports keep their standard values.
- **Redirect scope.**
  The firewall redirect applies to inbound network traffic only.
  Local loopback connections to `:47989` bypass the redirect and reach Sunshine directly if it is already running.
