# Mnemosyne - SQLite-Backed Memory Provider

## Purpose

SQLite-backed memory provider with sync and optional MCP server.

## Entry Point

- **Main file**: [mnemosyne.nix](../../../../../modules/nixos/ai/services/mnemosyne.nix)
- **Upstream**: [mnemosyne-oss/mnemosyne](https://github.com/mnemosyne-oss/mnemosyne)

## Architecture / Services / Scope

```mermaid
graph TB
    subgraph "NixAI Host"
        HC["Hermes Container<br/>(mnemosyne-hermes plugin)"]
        SS["Sync Server<br/>(mnemosyne sync-serve)"]
        MS["MCP Server<br/>(mnemosyne mcp)"]
        CD["Caddy Proxy"]
        CT["systemd Timer<br/>(sync client)"]
    end

    subgraph "External"
        EXT["External MCP Clients<br/>(Cursor, Claude Code)"]
        REMOTE["Remote Mnemosyne<br/>(laptop, other host)"]
    end

    HC -->|"plugin reads/writes"| DB[(mnemosyne.db<br/>in container)]
    CT -->|"mnemosyne sync --remote"| SS
    SS -->|"serve"| SDB[(mnemosyne.db<br/>/var/lib/mnemosyne)]
    MS -->|"mcp"| SDB
    CD -->|"reverse_proxy"| SS
    CD -->|"reverse_proxy"| MS
    EXT -->|"MCP/SSE"| CD
    REMOTE -->|"sync protocol"| CD
```

The module can run three kinds of services, each either natively on the host or inside a Docker container:

- **Sync server**, started with `mnemosyne sync-serve`: stdlib HTTP with no extra Python dependencies.
- **MCP server**, started with `mnemosyne mcp`: adds the `mcp` and `anyio` dependencies through the package's optional `mcp` group.
- **Sync client** - per-profile periodic sync to a remote server, driven by a systemd timer.

### Options

{{#include ../../../../generated/ai-services-mnemosyne-options.md}}

## Secrets

- `MNEMOSYNE_SYNC_KEY` - API key for sync server authentication, provided via `apiKeyFile` and loaded into the services through systemd credentials.

## Operational Notes / Assumptions

- Sync protocol is plain HTTP with delta-based bidirectional sync.
- Sync interval default is 10 minutes.
- The sync server binds dual-stack: [`mnemosyne-memory.nix`](../../../../../pkgs/python/mnemosyne-memory.nix)
  patches the stdlib `HTTPServer`, which is IPv4-only, to use `AF_INET6` when the host contains `:`.
  This is required for the IPv6-only cluster network.

### Usage Examples

#### Server-only

```nix
{
  services.mnemosyne = {
    enable = true;
    server.sync.enable = true;
  };
}
```

#### Client-only

```nix
{
  services.mnemosyne = {
    enable = true;
    client.sync.hermes = {
      enable = true;
      remote = "http://sync.example.com:8765";
      interval = "*:0/15";
    };
  };
}
```

## References

- [AI Modules](overview.md)
- [AI Agent](agents.md)
