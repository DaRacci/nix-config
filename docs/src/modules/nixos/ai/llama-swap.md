# Llama-swap - Local Inference

## Purpose

Local llama.cpp inference through llama-swap, with a shared model catalog, GGUF prefetching, and GPU-aware systemd defaults.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-ai-llama-swap.md}}

- **Upstream**: [llama-swap](https://llama-swap.ai)

## Architecture / Services / Scope

The module wraps `services.llama-swap` and owns the shared plumbing:

- Builds `llama-server` commands from `ai.inference.baseArgs` plus per-model `args`.
- Resolves `model`, `mmproj`, and `modelDraft` references against `ai.inference.files`.
- Generates the `llama-models-prefetch` oneshot service and orders `llama-swap.service` after it.
- Sets `StateDirectory`, `SupplementaryGroups`, and a persistent `store.path` by default.
- Merges `ai.inference.settings` over generated llama-swap settings.

Hosts provide only the model catalog and host-specific overrides:

- `package` selects the llama.cpp build, for example Vulkan on the server.
- `files` declares GGUF downloads by HuggingFace `repo`/`file` or direct `url`.
- `models` declares llama-server arguments, aliases, TTL, and capabilities.
- `groups` declares llama-swap model groups.
- `settings` overrides generated llama-swap settings such as `globalTTL` or `performance`.

### Options

{{#include ../../../../generated/ai-services-llama-swap-options.md}}

## Operational Notes / Assumptions

- `store.path` defaults to `/var/lib/llama-swap/llama-swap.db` under the configured `stateDirectory`.
  The default `StateDirectory` makes that path writable under upstream `ProtectSystem = "strict"`.
- `gpuGroups` defaults to `video` and `render` for GPU device access.
  Override it to `[ ]` on hosts without those groups.
- Host-specific reverse proxy, monitoring, and firewall settings stay in the host configuration.

### Usage Example

```nix
{
  ai.inference = {
    enable = true;
    package = pkgs.llama-cpp-vulkan;

    files.qwen = {
      repo = "unsloth/Qwen3.6-35B-A3B-GGUF";
      file = "Qwen3.6-35B-A3B-UD-Q2_K_XL.gguf";
      dest = "Qwen3.6-35B-A3B-UD-Q2_K_XL.gguf";
    };

    models."qwen3.6-35b" = {
      name = "Qwen3.6 35B-A3B";
      aliases = [ "qwen" ];
      model = "qwen";
      args = {
        alias = "qwen3.6-35b";
        ctx-size = 16384;
        jinja = true;
      };
    };

    settings.globalTTL = 300;
  };
}
```

## References

- [AI Modules](overview.md)
- [llama-swap](https://llama-swap.ai)
- [llama-swap performance monitoring](https://llama-swap.ai/docs/guides/operations/performance-monitoring)
