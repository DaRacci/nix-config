{
  description = ''
    Private inputs for NixOS Systems. These are used by the top level flake in the `nixos` partition.
  '';

  inputs = {
    # Central Inputs for other flakes to follow.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";
    rust-overlay.url = "github:oxalica/rust-overlay";
    rust-overlay.inputs.nixpkgs.follows = "nixpkgs";

    # Base Libraries & Tools
    nixos-hardware.url = "github:nixos/nixos-hardware";
    impermanence.url = "github:nix-community/impermanence";

    # Hardware & Boot
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.1.0";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        rust-overlay.follows = "rust-overlay";
        pre-commit.follows = "";
      };
    };
    disko = {
      url = "github:nix-community/disko/latest";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-compat.follows = "";
      };
    };
    ucodenix.url = "github:e-tho/ucodenix";

    # Services
    # TODO:https://github.com/Maroka-chan/VPN-Confinement/pull/69
    vpnconfinement.url = "github:DaRacci/VPN-Confinement/fix/ping-group-range";

    nixarr = {
      #TODO:https://github.com/nix-media-server/nixarr/pull/195
      url = "github:DaRacci/nixarr/fix/vpn-bazarr";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.vpnconfinement.follows = "vpnconfinement";
      inputs.website-builder.follows = "";
    };
    systemd-service-guardian = {
      url = "git+https://codeberg.org/Racci/systemd-service-guardian";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.follows = "";
    };
    trafilatura-scrape = {
      url = "git+https://codeberg.org/Racci/trafilatura_scrape";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # System Configurations
    jovian = {
      url = "github:Jovian-Experiments/Jovian-NixOS";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        nix-github-actions.follows = "";
      };
    };

    # Misc
    chaotic-nyx = {
      url = "github:chaotic-cx/nyx/nyxpkgs-unstable";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "";
        flake-schemas.follows = "";
      };
    };
    crtified-nur = {
      url = "github:CRTified/nur-packages";
      flake = false; # We aren't going to use this as a flake
    };
    forgesync = {
      url = "github:lukaswrz/forgesync";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ssh-guard = {
      url = "git+https://codeberg.org/Racci/ssh-guard";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
      inputs.flake-parts.follows = "flake-parts";
    };
    # TEMPORARY: upstream nixpkgs removed the MinIO package and NixOS module.
    # Pinned to the revision this repo used before the removal until storage
    # moves off MinIO. Remove once hosts use SeaweedFS exclusively.
    nixpkgs-minio.url = "github:NixOS/nixpkgs/1cabc318c11299f07ca53e3cb719854682fe6eb3";
  };

  outputs = _: { };
}
