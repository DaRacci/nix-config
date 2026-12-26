# AI Modules - Overview

## Purpose

The `modules/nixos/ai/` tree is the canonical home for AI infrastructure services in this NixOS configuration.
It provides first-class NixOS modules for AI-related daemons and services that are independent of any specific agent container.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-ai-overview.md}}

## Architecture / Services / Scope

### What belongs in `ai/`

| Location | Purpose | Examples |
| ---------------------------- | --------------------------------- | ------------------------------------------------------- |
| `modules/nixos/ai/agents/` | Agent container modules | AI Agent, with per-feature files under `agents/hermes/` |
| `modules/nixos/ai/services/` | AI infrastructure/sidecar daemons | Mnemosyne sync server, llama-swap local inference |

The `ai/` tree owns both the agent container and the standalone services it consumes.

## References

- [Agents](agents.md) - Hermes autonomous agent container and its per-feature modules
- [Profile Config Sync](profile-sync.md) - Per-profile `config.yaml` and `.env` reconciliation against the nix policy
- [Llama-swap](llama-swap.md) - Local llama.cpp inference with shared model catalog, GGUF prefetching, and GPU-aware systemd defaults
- [Mnemosyne](mnemosyne.md) - Sync server, optional MCP server, and sync client orchestration for the Mnemosyne SQLite-based memory provider
