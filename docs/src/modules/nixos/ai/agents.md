# AI Agents - Hermes Autonomous Agent

## Purpose

Autonomous AI Agent service powered by Hermes, providing intelligent task automation with security controls for code review and development tasks.
The module is provider-oriented. `default.nix` holds universal defaults, while each Hermes feature lives in its own file under `hermes/`.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-ai-agents.md}}

- **Upstream**: [Hermes Agent](https://github.com/nousresearch/hermes-agent)
- **Package**: The input and used package is a personal fork including our own patches and open PRs from upstream.

### File layout

- `default.nix` - entry point.
  Declares only the universal `enable` option shared by every agent backend.
- `hermes/default.nix` - import aggregator.
  Declares the local `services.ai-agent.settings` option, which deep-merges and is emitted once as `services.hermes-agent.settings`.
- `hermes/lib.nix` - shared helpers.
- `hermes/core.nix` - the agent container plus universal agent settings such as models wiring, auxiliary models, display, security and approvals.
- `hermes/dashboard.nix` - web dashboard unit and OIDC authentication.
- `hermes/memory.nix` - Mnemosyne long-term memory provider.
- `hermes/nix-gcroot.nix` - host-side GC roots for container direnv profiles.
- `hermes/post-start.nix` - `services.ai-agent.containerPostStart` commands.
- `hermes/profile-sync.nix` - per-profile `config.yaml` and `.env` reconciliation, plus the shared link matrix.
- `hermes/voice.nix` - voice input/output via Wyoming STT.
- `hermes/scraper.nix` - web search and extract scraper.
- `hermes/platform/*` - messaging platforms.
- `hermes/plugins/*` - Hermes plugins.

#### Options

{{#include ../../../../generated/ai-agents-options.md}}

## Architecture / Services / Scope

The module enables `services.hermes-agent` and adds optional components on top:

- **Dashboard** - a separate `hermes-dashboard` systemd service runs `docker exec` into the `hermes-agent` container
  to serve the dashboard under the `hermes` user.
- **Voice & STT** - optional voice input and output.
  With `services.ai-agent.voice.wyoming-stt.enable`, Hermes reuses an existing Wyoming faster-whisper server instead
  of running a separate Whisper instance; `HERMES_LOCAL_STT_COMMAND` is set to invoke `wyoming-transcribe`,
  which sends audio over the Wyoming protocol and returns the transcript.
- **OIDC Authentication** - optional OpenID Connect authentication for the dashboard using a **public PKCE client**.
- **Memory**, backed by Mnemosyne.
  With `services.ai-agent.memory.enable`, the memory provider switches to **Mnemosyne**,
  a local SQLite-backed memory system with semantic recall.
- **Host Nix GC roots** - optional `services.ai-agent.nixGcroot.enable` watches `$HERMES_HOME/state/gcroots/requests`
  and registers host-side indirect roots for container-side direnv profiles.

## Model Providers

Each model role is an ordered chain: `primary`, `vision`, `compression`, `simpleton`, and `brains`.
The lowest `priority` value becomes the primary model for that role, and the remaining entries become its ordered fallback chain.

Priorities must be unique per chain.

```nix
ai.models.primary = [
  {
    provider = "opencode-go";
    model = "deepseek-v4.1-flash";
    priority = 0;
  }
  {
    provider = "openrouter";
    model = "~deepseek/deepseek-flash-latest";
    priority = 1;
  }
];
```

Hermes receives the primary chain as `fallback_providers`,
and each auxiliary setting receives its chain as `fallback_chain`.
The primary chain also applies to delegated child agents.

## Secrets

{{#include ../../../../generated/sops/modules-nixos-ai-agents.md}}

Hermes requires API keys via environment files.
Configure via sops-nix:

```nix
sops = {
  secrets = {
    "AI_AGENT/OPENROUTER_API_KEY" = { };
    "AI_AGENT/OPENCODE_GO_API_KEY" = { };
  };
  templates."HERMES_ENV".content = ''
    OPENROUTER_API_KEY=${config.sops.placeholder."AI_AGENT/OPENROUTER_API_KEY"}
    OPENCODE_GO_API_KEY=${config.sops.placeholder."AI_AGENT/OPENCODE_GO_API_KEY"}
  '';
};

services.hermes-agent.environmentFiles = [ config.sops.templates."HERMES_ENV".path ];
```

The module itself declares secrets for the enabled optional components:

- API server token, `AI_AGENT/API_SERVER_TOKEN` by default, authenticates the OpenAI-compatible API server.
- Discord bot token, `AI_AGENT/DISCORD_BOT_TOKEN` by default, for the Discord platform.
- Home Assistant token, `AI_AGENT/HASSIO_TOKEN` by default, for the Home Assistant platform.
- Dashboard OIDC uses a public PKCE client, so no client secret is stored.

## Operational Notes / Assumptions

### Usage Example

```nix
{ ... }: {
  services.ai-agent = {
    enable = true;
  };
}
```

### Voice & STT

Enable voice input and output with `services.ai-agent.voice.enable = true;`.
To reuse an existing Wyoming faster-whisper server instead of running a separate Whisper instance:

```nix
{ ... }: {
  services.ai-agent = {
    enable = true;
    voice = {
      enable = true;
      wyoming-stt.enable = true;
    };
  };
}
```

### Dashboard & OIDC

Enable the web dashboard with `services.ai-agent.dashboard.enable = true;`, and OIDC authentication with `services.ai-agent.dashboard.oidc.enable = true;`:

```nix
{ ... }: {
  services.ai-agent = {
    enable = true;
    dashboard = {
      enable = true;
      publicURL = "https://dashboard.example.com";
      oidc = {
        enable = true;
        provider = "self-hosted";
        issuer = "https://auth.example.com/oauth2/openid/hermes";
        clientId = "hermes";
        scopes = [ "openid" "profile" "email" ];
      };
    };
  };
}
```

### Memory

Enable long-term memory with `services.ai-agent.memory.enable = true;`:

```nix
{ ... }: {
  services.ai-agent = {
    enable = true;
    memory.enable = true;
  };
}
```

This registers the `mnemosyne-hermes` plugin and writes these `settings.memory.mnemosyne` defaults:

- `auto_sleep = true` with `sleep_threshold = 5` - working memory is consolidated into the episodic store once the threshold is reached.
- `profile_isolation = true` - every Hermes profile in the container has its own bank at `mnemosyne/data/banks/<profile>/mnemosyne.db`.
- `shared_surface_read = true` - `mnemosyne_recall` merges shared-surface results into private-bank recall and tags each result with its origin.
- `tools = null` - expose every `mnemosyne_*` tool.

## References

- [Hermes Agent](https://hermes-agent.nousresearch.com/)
- [Mnemosyne](mnemosyne.md)
- [NixAI host](../../../hosts/server/nixai.md)
