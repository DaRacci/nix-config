{
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkOption
    types
    ;
in
{
  options.server.nixPool = {
    enable = mkEnableOption "shared Incus local-overlay Nix store pool";

    package = mkOption {
      type = types.package;
      default = pkgs.nixVersions.latest;
      defaultText = lib.literalExpression "pkgs.nixVersions.latest";
      description = ''
        CppNix package used by the pool daemon. It must support the
        `local-overlay-store` feature; Lix does not implement it.
      '';
    };

    storeRoot = mkOption {
      type = types.str;
      default = "/run/nixito/pool/merged";
      description = "Root of the merged local-overlay store (contains nix/store).";
    };

    upperDir = mkOption {
      type = types.str;
      default = "/var/lib/nixito/pool/upper";
      description = "Shared writable overlay upper directory.";
    };

    workDir = mkOption {
      type = types.str;
      default = "/var/lib/nixito/pool/work";
      description = "Overlay work directory; must be on the same filesystem as upperDir.";
    };

    stateDir = mkOption {
      type = types.str;
      default = "/var/lib/nixito/pool/state";
      description = "Pool Nix state directory (database, gcroots, daemon socket).";
    };

    logDir = mkOption {
      type = types.str;
      default = "/var/lib/nixito/pool/log";
      description = "Pool Nix build log directory.";
    };

    lower = {
      dataset = mkOption {
        type = types.str;
        default = "rpool/nix";
        description = "ZFS dataset containing the host /nix store that is snapshotted as the read-only lower layer.";
      };

      snapshotPrefix = mkOption {
        type = types.str;
        default = "base-";
        description = "Prefix for base snapshots on `lower.dataset`.";
      };

      mountRoot = mkOption {
        type = types.str;
        default = "/run/nixito/base/active";
        description = "Stable mount root exposing the selected base snapshot as `<mountRoot>/nix`.";
      };
    };

    zfs = {
      poolDataset = mkOption {
        type = types.str;
        default = "rpool/nixpool";
        description = "ZFS dataset holding the shared overlay upper, work, state and logs.";
      };
    };

    incus = {
      profileName = mkOption {
        type = types.str;
        default = "nix-pool";
        description = "Incus profile that binds the shared pool into containers.";
      };
    };

    signing = {
      poolKeySecret = mkOption {
        type = types.str;
        default = "NIX_POOL_SIGNING_KEY";
        description = "SOPS secret name holding the pool's Nix signing secret key.";
      };

      poolPublicKey = mkOption {
        type = types.str;
        default = "";
        description = "Pool signing public key trusted by the host Nix daemon.";
      };

      hostKeySecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Optional SOPS secret name holding the host's Nix signing secret key.";
      };

      hostPublicKey = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Optional host signing public key trusted by the pool daemon.";
      };
    };

    daemon = {
      maxJobs = mkOption {
        type = types.str;
        default = "auto";
        description = "Maximum parallel jobs for the pool daemon.";
      };

      substituters = mkOption {
        type = types.listOf types.str;
        default = [
          "https://cache.nixos.org"
          "https://nix-community.cachix.org"
          "https://cache.racci.dev/global"
        ];
        description = "Binary cache substituters for the pool daemon.";
      };

      publicKeys = mkOption {
        type = types.listOf types.str;
        default = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
          "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
          "global:OKNSxDYKp8Q8Tr5/5Bc7CYVSfvdFQV0dMhpG0fOAG0k="
        ];
        description = "Trusted public keys for the pool daemon.";
      };
    };

    gc = {
      enable = mkEnableOption "periodic garbage collection of the shared pool store" // {
        default = false;
      };

      schedule = mkOption {
        type = types.str;
        default = "Sun *-*-* 03:00:00";
        description = "Systemd timer calendar for pool GC.";
      };
    };

    health = {
      enable = mkEnableOption "pool health metrics" // {
        default = true;
      };
    };
  };
}
