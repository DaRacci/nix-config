# Server SSH - Root Login Development Shell

## Purpose

The SSH submodule enhances administrative access by providing a session-only environment tailored for server management.
It automatically transitions interactive root SSH sessions into a dedicated development shell,
ensuring consistent tooling and a powerful shell experience across server environments, and removes the need for manual setup of common tools and aliases.

## Entry Point

{{#include ../../../../generated/entry-points/modules-nixos-server-ssh.md}}

### Options

{{#include ../../../../generated/server-ssh-shell-options.md}}

## Architecture / Services / Scope

The module consists of two parts:

### Auto-entry Logic

- Evaluates `shell.nix` at system build time with the host's pinned `pkgs` and generates a `bin/ssh-shell` launcher
  from the `mkShellNoCC` package list and `shellHook`.
- Each package path is stripped of store context and resolved at login with `nix-store --realise --option max-jobs 0`.
  Packages available in the binary cache are fetched and given per-package indirect GC roots.
  Packages that arent cached are skipped instead of being built locally, and skipped packages are remembered per launcher under `/run/ssh-shell` until reboot.
- Fetches show an updating `[X/Y] fetching package from <cache url>...` spinner on stderr, parsed from `nix-store`'s `copying path ... from '<url>'` output.
- Stale `ssh-shell-*` roots are removed on activation and on every login, keeping only roots for the current package list.
- Modifies `/etc/bashrc` to detect interactive root logins via SSH.
  It evaluates several conditions before launching the session shell:
  - User must be root.
  - Session must come over SSH, with `SSH_CONNECTION` set.
  - Session must be interactive, with `stdin` as a TTY.
  - No active session shell is detected because `SSH_NIX_SHELL` is unset.
  - User has not opted out via `NIX_SKIP_SHELL`.
- Configures OpenSSH to accept the `NIX_SKIP_SHELL` environment variable from clients, allowing remote users to bypass the auto-shell entry when necessary.

### Session Environment

- The default session environment contains:
  - **Modern Shells**: Fish shell with Starship prompt, Zoxide navigation, and Carapace completions.
  - **Enhanced Tooling**: Replacements for standard utilities, so `bat` replaces `cat`, `fd` replaces `find`, `ripgrep` replaces `grep` and `procs` replaces `ps`.
  - **System Diagnostics**: Tools like `btop`, `doggo`, `gping`, `inxi`, and `hyfetch`.
- `shell.nix` remains a normal `mkShellNoCC` definition; the launcher builds `PATH` from its inputs and runs its `shellHook`.

## Operational Notes / Assumptions

### Opt-Out Behaviour

Set the `NIX_SKIP_SHELL` environment variable on your local machine before connecting to log in as root without entering the specialised shell:

```bash
NIX_SKIP_SHELL=1 ssh root@your-server
```

This is particularly useful for automated scripts or troubleshooting scenarios where the standard Bash environment is preferred.

### Guard Mechanism

The auto-entry script uses the `SSH_NIX_SHELL` environment variable to prevent recursive shell entries.

### GC Roots

- Package paths in the launcher are plain strings without store context, so the system closure does not depend on them.
  Only the launcher and Fish init are in the system closure.
- Each realised package gets an indirect root at `/nix/var/nix/gcroots/per-user/root/ssh-shell-<store-basename>`.
- On a new generation's activation, roots that no longer match the current launcher package list are deleted.
  The next `nix-collect-garbage` can then remove the old package store paths.
- Old system generations still root their own launcher and Fish init until those generations are removed, but they do not reference old shell packages.

## References

- [OpenSSH Manual](https://www.openssh.com/manual.html)
- [Nix-shell Documentation](https://nixos.org/manual/nix/stable/command-ref/nix-shell.html)
