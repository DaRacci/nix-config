# Voxtype

## Purpose

Provides push-to-talk voice-to-text through [Voxtype](https://voxtype.io), with a declarative config and an auto-started daemon.

## Entry Point

{{#include ../../../generated/entry-points/modules-home-manager-voxtype.md}}

## Architecture / Services / Scope

The module installs the Voxtype package plus an optional OSD frontend.
The package defaults to the variant that matches the host GPU, using the Facter-derived `hardware.graphics` detection:

| Engine | AMD | NVIDIA | Neither |
| ------------ | --------------- | ----------- | --------- |
| ONNX engines | `onnx-migraphx` | `onnx-cuda` | `onnx` |
| `whisper` | `rocm` | `vulkan` | `default` |

Voxtype prefers an integrated AMD GPU even when an NVIDIA dGPU is present, which keeps the transcription model off the NVIDIA VRAM pool.
Otherwise NVIDIA is preferred over discrete AMD graphics.
This preference is local to Voxtype; accelerator allocation elsewhere stays NVIDIA-first.
Facter classifies AMD device IDs below `0x6000` as integrated.

When `osConfig` is unavailable, the module falls back to the CPU ONNX package.
Set `package` explicitly to override the selection.
The `voxtype` flake input follows the main `nixpkgs`, so all variants use the host's ROCm/CUDA generation instead of pulling a second one.
System `onnxruntime` no longer propagates `oniguruma` or `sqlite`, so the module adds both to the unwrapped variant and OSD frontend.
The config is written with `pkgs.writers.writeTOML` to `~/.config/voxtype/config.toml`.

For `parakeet`, the default model follows the pinned upstream version: `parakeet-tdt-0.6b-v3-Q8_0.gguf` on Voxtype 2.0 and later, `parakeet-tdt-0.6b-v3` before.
Voxtype 2.0 removed ONNX Runtime and runs every engine on native GGUF weights, so it rejects the 1.x ONNX model names at runtime.

### Options

{{#include ../../../generated/programs-voxtype-options.md}}

### Opinionated Defaults

This module has my opinionated defaults, if you need to override anything you can use `extraConfig`.

### Usage Example

```nix
{
  programs.voxtype = {
    enable = true;
    hotkey.key = "F8";
    extraConfig.text.spoken_punctuation = true;
  };
}
```

## Auto-Install Model

When `autoDownloadModel` is enabled, the `voxtype-model-download.service` systemd user service runs `voxtype setup --download --model <model> --quiet --no-post-install` once at login.
It runs before the Voxtype daemon when `autoStart` is enabled and exits quickly when the model is already installed.
A failed download is logged and ignored, so it never blocks the session or the daemon.

## Operational Notes / Assumptions

- Models live in `~/.local/share/voxtype/models` and are persisted through `user.files.persistence`.
- Dictation state and meeting history under `~/.local/state/voxtype` are persisted too.
- `osd-gtk4` must remain on `PATH` for the daemon to find the OSD frontend.
- The hotkey uses evdev, normally readable through the logind seat ACL.
