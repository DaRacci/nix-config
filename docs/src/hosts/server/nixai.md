# NixAI - AI Agent Host

## Purpose

`nixai` is the AI infrastructure host.
It runs the AI agent, local inference via llama-swap, Mnemosyne memory sync, and voice services.

## Entry Point

- **Main file**: [`hosts/server/nixai/default.nix`](../../../../hosts/server/nixai/default.nix)
- **Supporting files**: `ai-agent.nix`, `backend.nix`, `mnemosyne.nix`, `voice.nix`.

## Architecture / Services / Scope

### AI Agent

- Containerised AI agent with a web dashboard, an OpenAI-compatible API server, and a webhook platform.
- The primary model runs on OpenCode Go as `deepseek-v4.1-flash`, with OpenRouter as the fallback provider.
- Memory is enabled, backed by Mnemosyne sync.
- Voice is enabled, using the local Wyoming STT server.
- A hardened SSH daemon is provisioned inside the container for agent administration.

### Local Inference

- Runs local models on the host's AMD iGPU through Vulkan, loading chat, edit, decision,
  embedding, TTS, ASR and vision models.
- Used by the agent for local model access.
- The IO Coordinator Caddy proxy exposes the llama-swap at `https://inference.racci.dev`.

### Mnemosyne

- Mnemosyne memory provider sync server, used by the agent for persistent memory.
  Served on its own vhost and bound on `[::]` for cluster access.

### Voice

- Wyoming Piper handles TTS and faster-whisper handles STT, with both servers exposed over TCP for local voice assistants.
- Both bind on `[::]`, because the cluster network is IPv6-only.
  Zeroconf discovery stays off: upstream advertises the bind host through `inet_aton`, which rejects IPv6 addresses.
  Clients reach the servers through the Caddy proxy instead.

## Secrets

### Declared secrets

| Secret key | Purpose |
| ----------------------------- | ------------------------ |
| `AI_AGENT/OPENROUTER_API_KEY` | OpenRouter API key for fallback and auxiliary models |
| `AI_AGENT/OPENCODE_GO_API_KEY` | OpenCode Go API key for the primary model |
| `AI_AGENT/DISCORD_BOT_TOKEN` | Discord bot token |
| `AI_AGENT/API_SERVER_TOKEN` | Agent API server auth |
| `MNEMOSYNE_SYNC_KEY` | Mnemosyne sync API key |

## Operational Notes / Assumptions

- llama-swap relies on the AMD iGPU through Vulkan; ROCm on the iGPU is unreliable.
- The agent dashboard, Mnemosyne, and the voice/whisper endpoints are exposed through the IO Coordinator reverse proxy.
- The agent's SSH port is opened to the subnet for administration.
- The gateway control directory at `/var/lib/hermes/.hermes` is narrowed to `0750` by an appended `systemd.tmpfiles` rule
  in [`hermes/core.nix`](../../../../modules/nixos/ai/agents/hermes/core.nix):
  the gateway client refuses a control directory another user can write, while the upstream module creates it `2770` so group members share it.
  The state directory and the `.hermes` subdirectories keep `2770`, because the container relies on the `setgid` bit when it changes ownership.

## References

- [Hermes Agent](https://hermes-agent.nousresearch.com/)
- [llama-swap](https://llama-swap.ai)
- [llama-swap performance monitoring](https://llama-swap.ai/docs/guides/operations/performance-monitoring)
- [Mnemosyne](../../modules/nixos/ai/mnemosyne.md)
- [IO Coordinator](../../hosts/server/nixio.md)
