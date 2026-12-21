# Modules Overview

## Purpose

This section provides an overview of the custom NixOS and Home-Manager modules defined in this repository.
These modules allow for modular and reusable configurations across different hosts and users.

## Architecture / Services / Scope

### Entry Points

- `modules/fragments/`: Class-neutral module fragments imported explicitly by wrappers.
  - [Fragments Overview](fragments/overview.md)
- `modules/nixos/`: Contains NixOS-specific modules.
  - `Core Module`
    - [Display Manager](nixos/core/display_manager.md)
    - [Remote Desktop & Streaming](nixos/core/remote.md)
    - [Virtualisation](nixos/core/virtualisation.md)
  - [Server Module](nixos/server/default.md)
    - [Dashboard Module](nixos/server/dashboard.md)
    - [Network Module](nixos/server/network.md)
    - [Distributed Builds Module](nixos/server/distributed_builds.md)
    - [Nix Pool Module](nixos/server/nix_pool.md)
    - [Database Module](nixos/server/database.md)
    - [Storage Module](nixos/server/storage.md)
    - [Proxy Module](nixos/server/proxy.md)
    - [SSH Module](nixos/server/ssh.md)
  - [Services](nixos/services/default.md)
    - [Huntress](nixos/services/huntress.md)
    - [Metrics](nixos/services/metrics.md)
    - [Tailscale](nixos/services/tailscale.md)
  - [AI Modules](nixos/ai/overview.md)
    - [Agents](nixos/ai/agents.md)
    - [Profile Config Sync](nixos/ai/profile-sync.md)
    - [Mnemosyne](nixos/ai/mnemosyne.md)
- `modules/flake/`: Flake-level modules for cross-host configuration.
  - [Flake Allocations](flake/allocations.md)
- `data/`: Shared repository facts and their validation, documented in [Shared Data](../data.md).
- `modules/home-manager/`: Contains Home-Manager-specific modules.
  - `Programs`
    - [Shell Program Set](home-manager/programs/shell.md)
    - [list-ephemeral](home-manager/programs/list_ephemeral.md)
  - [Audio](home-manager/audio.md)
  - [DIY & Making](home-manager/diy.md)
  - [Development](home-manager/development.md)
  - [AI Editors & Assistants](home-manager/ai.md)
  - [Hyprland](home-manager/hyprland.md)
