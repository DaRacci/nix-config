{
  inputs,
  pkgs,
  lib,
  ...
}:
let
  # Hermes requires plugins to be compiled in the same python version.
  # hermes-agent exposes the interpreter it was built with (pm/lock.json), so
  # take the plugin packages from that set rather than a hardcoded python3NNPackages.
  hermesPythonVersion = pkgs.hermes-agent.python.pkgs;
in
{
  # VR Stuff
  alvr-bin = pkgs.callPackage ./alvr-bin { };

  # Racing Games
  monocoque = pkgs.callPackage ./monocoque { };

  code-review-graph = pkgs.python3Packages.callPackage ./code-review-graph { };

  # Wyoming STT Client for Hermes
  wyoming-transcribe-client = pkgs.callPackage ./wyoming-transcribe-client { };

  # Misc
  backup-runner = pkgs.callPackage ./backup-runner { };
  huntress = pkgs.callPackage ./huntress { };
  drive-stats = pkgs.callPackage ./drive-stats { };
  lidarr-plugins = pkgs.callPackage ./lidarr-plugins { };
  hypr-gamemode = pkgs.callPackage ./hypr-gamemode { };
  on-demand = pkgs.callPackage ./on-demand { nixPackage = pkgs.lix; };
  uvtools = pkgs.callPackage ./uvtools { };
  split-tree-overlay = pkgs.callPackage ./split-tree-overlay { };
  freecad-fasteners = (pkgs.callPackage ./freecad-addons { }).fasteners;
  freecad-mcp = (pkgs.callPackage ./freecad-addons { }).freecad-mcp;

  # Hermes Agent Python Plugins
  mnemosyne-memory = hermesPythonVersion.callPackage ./python/mnemosyne-memory.nix {
    inherit (pkgs) fastembed-hermes;
  };
  mnemosyne-hermes = hermesPythonVersion.callPackage ./python/mnemosyne-hermes.nix {
    inherit (pkgs) mnemosyne-memory;
  };
  mnemosyne-memory-all = pkgs.mnemosyne-memory.overridePythonAttrs (old: {
    dependencies = lib.unique (old.dependencies ++ old.passthru.optional-dependencies.all);
  });
  rtk-hermes = hermesPythonVersion.callPackage ./python/rtk-hermes.nix { };
  hermes-curator-evolver = hermesPythonVersion.callPackage ./python/hermes-curator-evolver.nix { };

  # Home Assistant Python Packages
  terminal-manager = pkgs.python3Packages.callPackage ./python/terminal-manager.nix { };
  ssh-terminal-manager = pkgs.python3Packages.callPackage ./python/ssh-terminal-manager.nix { };
  pyuptimekuma = pkgs.python3Packages.callPackage ./python/pyuptimekuma.nix { };
  pyarlo = pkgs.python3Packages.callPackage ./python/pyarlo.nix { };

  # Hermes profile reconciliation
  profile-sync = pkgs.python3Packages.callPackage ./python/profile-sync.nix { };

  # Scripts n stuff
  new-host = pkgs.callPackage ./helpers/new-host.nix { };
  list-ephemeral = pkgs.callPackage ./list-ephemeral { };
  inherit (pkgs.callPackage ./scripts { inherit lib; })
    colour-picker
    folder-diff
    compressor
    ocr-region
    orca-slicer-git-sync
    nvidia-booted-userspace
    screenshot
    ssh-relay
    ssh-to-age-keys
    sunshine-tools
    swfs-mount-hooks
    virtualisation-tools
    wait-for-db-tools
    wlprop
    xdg-portal-gtk-refresh
    ;

  inherit (pkgs.callPackage ./nix-pool { })
    nix-pool-base-refresh
    nix-pool-base-snapshot
    nix-pool-base-mount
    nix-pool-base-unmount
    nix-pool-ctl
    nix-pool-gc
    nix-pool-health
    nix-pool-mount
    nix-pool-pin
    nix-pool-promote
    nix-pool-publish
    nix-pool-remount-hook
    nix-pool-unmount
    ;

  # Alloy Dynamic Capture
  inherit (pkgs.callPackage ./alloy-dynamic-capture { })
    alloy-dynamic-capture-api
    alloy-dynamic-capture-ctl
    alloy-dynamic-capture-relay
    ;

  # Wine Apps
  take-control-viewer = pkgs.callPackage ./take-control-viewer {
    inherit (inputs.erosanix.lib.x86_64-linux) mkWindowsAppNoCC;
    wine = pkgs.wineWow64Packages.full;
  };

  lix-woodpecker = pkgs.callPackage ./lix-woodpecker {
    inherit inputs;
  };

  jj-desc = pkgs.callPackage ./jj-desc { };
  jj-pre-push = pkgs.python3Packages.callPackage ./jj-pre-push { };
}
