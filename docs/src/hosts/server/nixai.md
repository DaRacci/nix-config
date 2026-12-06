# NixAI — AI Agent Host

## Purpose

`nixai` is the AI infrastructure host.
It runs the AI agent, local inference via llama-swap, Mnemosyne memory sync, and voice services.

## Entry Point

- **Main file**: [`hosts/server/nixai/default.nix`](../../../../hosts/server/nixai/default.nix)
- **Supporting files**: `ai-agent.nix`, `backend.nix`, `mnemosyne.nix`, `voice.nix`.

## Architecture / Services / Scope

### AI Agent

- Containerised AI agent with a web dashboard, an OpenAI-compatible API server, and a webhook platform.
- Primary model runs on OpenCode Go (`deepseek-v4.1-flash`), with OpenRouter as the fallback provider.
- Memory is enabled, backed by Mnemosyne sync.
- Voice is enabled, using the local Wyoming STT server.
- A hardened SSH daemon is provisioned inside the container for agent administration.

### Local Inference

- Runs local models on the host's AMD iGPU through Vulkan, loading chat, edit, decision,
  embedding, TTS, ASR and vision models.
- Used by the agent for local model access.
- The IO Coordinator Caddy proxy exposes the llama-swap at `https://inference.racci.dev`.

### Mnemosyne (`mnemosyne.nix`)

- Mnemosyne memory provider sync server, used by the agent for persistent memory.
  Served on its own vhost.

### Voice (`voice.nix`)

- Wyoming Piper (TTS) and faster-whisper (STT) servers exposed over TCP for local voice assistants.

## Secrets

### Declared secrets

| Secret key | Purpose |
| ----------------------------- | ------------------------ |
| `AI_AGENT/OPENROUTER_API_KEY` | OpenRouter model API key (fallback and auxiliary models) |
| `AI_AGENT/OPENCODE_GO_API_KEY` | OpenCode Go model API key (primary model) |
| `AI_AGENT/DISCORD_BOT_TOKEN` | Discord bot token |
| `AI_AGENT/API_SERVER_TOKEN` | Agent API server auth |
| `MNEMOSYNE_SYNC_KEY` | Mnemosyne sync API key |

## Operational Notes / Assumptions

- llama-swap relies on the AMD iGPU through Vulkan; ROCm on the iGPU is unreliable.
- llama-swap's build-time config validation is disabled (`validateConfigFile = false` in `backend.nix`).
  Upstream's validator runs `llama-swap -validate` in the build sandbox, where the configured
  store path (`/var/lib/llama-swap`) does not exist, so the system cannot build. The service still
  parses the same configuration at startup and fails fast on a bad one.
- The agent dashboard, Mnemosyne, and the voice/whisper endpoints are exposed through the IO Coordinator reverse proxy.
- The agent's SSH port is opened to the subnet for administration.
- The gateway control directory (`/var/lib/hermes/.hermes`) is narrowed to `0750` by an appended `systemd.tmpfiles` rule
  in [`hermes/core.nix`](../../../../modules/nixos/ai/agents/hermes/core.nix):
  the gateway client refuses a control directory another user can write, while the upstream module creates it `2770` so group members share it.
  The state directory and the `.hermes` subdirectories keep `2770`, because the container relies on the `setgid` bit when it changes ownership.

## References

- [Hermes Agent](https://hermes-agent.nousresearch.com/)
- [llama-swap](https://llama-swap.ai)
- [llama-swap performance monitoring](https://llama-swap.ai/docs/guides/operations/performance-monitoring)
- [Mnemosyne](../../modules/nixos/ai/mnemosyne.md)
- [IO Coordinator](../../hosts/server/nixio.md)
