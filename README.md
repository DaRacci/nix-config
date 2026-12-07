<!-- START DOCS -->

# Nix Config

This is my interpretation of the perfect nix flake, this powers my desktops, laptops, servers, vms, containers, and all aspects of my computers.

## Features

- **Automated Discovery**: Hosts and users are automatically configured from filesystem structure
- **Automated Persistence**: TempFS with persistable components using [Impermanence] or BTRFS snapshotting
- **Secret Management**: Encrypted secrets in [NixOS] and [home-manager] with [sops-nix] and [sops]
- **Automated Updates**: Flake dependency updates through Github Actions using [Update-flake-lock]
- **Hardware Acceleration**: Automatic hardware acceleration support detection and configuration
- **Modular Architecture**: Custom modules and overlays for extensibility

## Supported Configurations

- [NixOS]-managed systems with automatic configuration discovery:
  - **Desktops** - Personal workstations and development environments
  - **Servers** - Infrastructure services and automation
  - **Laptops** - Portable systems with power management

## Repository Structure

The repository uses an **automatic discovery system** that scans the filesystem to build configurations:

```text
.
|-- home              # Root for all user homes, auto-discovered
|  |-- {username}     # User-specific configurations
|  `-- shared         # Shared home-manager modules
|-- hosts             # Root for all hosts, auto-discovered by device type
|  |-- shared         # Auto-imported modules for all hosts
|  |    |-- global    # Core system configuration, including locale and networking
|  |    `-- optional  # Optional modules for specific use cases
|  |-- desktop        # Desktop NixOS systems
|  |    |-- shared    # Auto-imported modules for desktops
|  |    |-- {host}    # Individual desktop host configurations
|  |-- laptop         # Laptop NixOS Systems
|  |    |-- shared    # Auto-imported modules for laptops
|  |    `-- {host}    # Individual laptop host configurations
|  `-- server         # Server NixOS Systems
|       |-- shared    # Auto-imported modules for servers
|       `-- {host}    # Individual server host configurations
|-- lib               # Extensions to nixpkgs lib and custom builders
|  `-- builders       # System and home-manager configuration builders
|-- modules           # Custom NixOS and home-manager modules
|-- overlays          # NixPkgs overlays for package modifications
|-- pkgs              # Custom packages not in nixpkgs
`-- docs              # Additional documentation
```

### Auto-Discovery Mechanism

The flake automatically discovers:

- **Hosts**: By scanning `hosts/{device-type}/` directories except `shared/`
- **Users**: By scanning `home/` directories and matching with existing hosts
- **Hardware Acceleration**: Support based on predefined host lists

<!-- STOP DOCS -->

## Documentation

All documentation is generated using [mdBook] and can be found in the `docs/` directory.
This is available at [https://daracci.github.io/nix-config](https://daracci.github.io/nix-config).

## Resources ive used as inspiration or based components on

Huge thanks to the people who worked on these repositories.

- https://github.com/pinpox/nixos/tree/main
- https://github.com/25ASAB015/nix-dotfiles - Referenced for crafting the AI agents, skills and openspec config
- https://github.com/knoopx/pi/ - Referenced for yet again more AI skills.

[home-manager]: https://github.com/nix-community/home-manager
[impermanence]: https://github.com/nix-community/impermanence
[mdbook]: https://github.com/rust-lang/mdBook
[nixos]: https://nixos.org/
[sops]: https://github.com/mozilla/sops
[sops-nix]: https://github.com/Mic92/sops-nix
[update-flake-lock]: https://github.com/DeterminateSystems/update-flake-lock
