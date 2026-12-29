{
  pkgs ? import <nixpkgs> { },
}:
let
  inherit (pkgs)
    bat
    btop
    carapace
    curl
    doggo
    duf
    dust
    fd
    fish
    gawk
    git
    gping
    helix
    hyfetch
    inxi
    less
    lsof
    ncdu
    openssh
    pciutils
    procs
    ripgrep
    starship
    ttl
    uutils-coreutils-noprefix
    uutils-findutils
    zoxide
    ;
  packages = [
    # Prompts and shells
    starship
    zoxide
    carapace
    fish

    # CLI utilities
    ripgrep
    fd
    bat
    procs
    doggo
    helix
    btop
    gping
    dust
    duf
    ncdu
    ttl

    # Core tooling typically expected
    uutils-coreutils-noprefix
    uutils-findutils
    gawk
    less
    openssh
    git
    curl
    lsof

    # System Info
    inxi
    pciutils
    hyfetch
  ];
  fishInit = pkgs.writeText "fish-init.fish" ''
    # Fish 4.10 embeds its functions, so share/fish/functions does not exist.
    # Preload zoxide's internal cd wrapper from the embedded cd.fish when available.
    if status list-files functions/cd.fish &>/dev/null
      status get-file functions/cd.fish | string replace --regex -- '^function cd\s' 'function __zoxide_cd_internal ' | source
    else
      function __zoxide_cd_internal
        builtin cd $argv
      end
    end

    zoxide init fish | source
    starship init fish | source
    carapace _carapace fish | source

    alias grep='rg'
    alias cat='bat'
    alias ps='procs'
    alias find='fd'
  '';
in
pkgs.mkShellNoCC {
  name = "ssh-shell";

  inherit packages;
  passthru.sshShellPackages = packages;

  shellHook = ''
    exec fish --no-config -C 'source ${fishInit}'
  '';
}
