{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (builtins)
    hashString
    unsafeDiscardStringContext
    ;
  inherit (lib)
    concatMapStrings
    concatMapStringsSep
    concatStringsSep
    escapeShellArg
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  inherit (types)
    path
    ;
  inherit (pkgs)
    writeShellScriptBin
    ;

  cfg = config.server.sshShell;

  shell = import cfg.shellFile { inherit pkgs; };
  shellPackages =
    shell.passthru.sshShellPackages or ((shell.nativeBuildInputs or [ ]) ++ (shell.buildInputs or [ ]));

  # Stdenv rewrites shell inputs to dev outputs; use the bin output when available.
  # Strip store context so missing optional packages are not required by the system closure.
  packages = map (p: {
    name = p.name or (baseNameOf (if p ? bin then p.bin.outPath else p.outPath));
    path = unsafeDiscardStringContext (if p ? bin then p.bin.outPath else p.outPath);
  }) shellPackages;

  launcherId = hashString "sha256" (concatStringsSep "\n" (map (p: p.path) packages));

  cleanupRoots = ''
    ssh_shell_gcroots=/nix/var/nix/gcroots/per-user/root

    declare -A ssh_shell_keep_root=()
    ${concatMapStrings (p: ''
      ssh_shell_keep_root[${escapeShellArg "ssh-shell-${baseNameOf p.path}"}]=1
    '') packages}

    for ssh_shell_root in "$ssh_shell_gcroots"/ssh-shell-*; do
      [ -e "$ssh_shell_root" ] || [ -L "$ssh_shell_root" ] || continue
      ssh_shell_name=$(basename "$ssh_shell_root")
      if [ -z "''${ssh_shell_keep_root[$ssh_shell_name]:-}" ]; then
        if [ -d "$ssh_shell_root" ] && [ ! -L "$ssh_shell_root" ]; then
          rm -rf "$ssh_shell_root"
        else
          rm -f "$ssh_shell_root"
        fi
      fi
    done
    rm -f "$ssh_shell_gcroots/ssh-shell"
  '';

  launcher = writeShellScriptBin "ssh-shell" ''
    ${cleanupRoots}

    ssh_shell_gcroots=/nix/var/nix/gcroots/per-user/root
    ssh_shell_skip_dir=/run/ssh-shell
    ssh_shell_launcher_id=${escapeShellArg launcherId}
    mkdir -p "$ssh_shell_skip_dir" 2>/dev/null || true

    ssh_shell_pkg_paths=(
      ${concatMapStringsSep "\n" (p: "  ${escapeShellArg p.path}") packages}
    )
    ssh_shell_pkg_names=(
      ${concatMapStringsSep "\n" (p: "  ${escapeShellArg p.name}") packages}
    )

    ssh_shell_total_pkgs=''${#ssh_shell_pkg_paths[@]}
    ssh_shell_present=()
    ssh_shell_pending=()
    ssh_shell_i=0
    while [ "$ssh_shell_i" -lt "$ssh_shell_total_pkgs" ]; do
      ssh_shell_pkg="''${ssh_shell_pkg_paths[$ssh_shell_i]}"
      ssh_shell_root="$ssh_shell_gcroots/ssh-shell-$(basename "$ssh_shell_pkg")"
      ssh_shell_marker="$ssh_shell_skip_dir/$ssh_shell_launcher_id-$ssh_shell_i"
      if [ -e "$ssh_shell_pkg" ]; then
        ssh_shell_present[$ssh_shell_i]=1
        rm -f "$ssh_shell_marker"
        if [ ! -e "$ssh_shell_root" ]; then
          nix-store --realise \
            --option max-jobs 0 \
            --add-root "$ssh_shell_root" \
            --indirect \
            "$ssh_shell_pkg" >/dev/null 2>&1 || true
        fi
      elif [ ! -e "$ssh_shell_marker" ]; then
        ssh_shell_pending+=("$ssh_shell_i")
      fi
      ssh_shell_i=$((ssh_shell_i + 1))
    done

    ssh_shell_spinner=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
    ssh_shell_total=''${#ssh_shell_pending[@]}
    ssh_shell_step=0
    for ssh_shell_i in "''${ssh_shell_pending[@]}"; do
      ssh_shell_step=$((ssh_shell_step + 1))
      ssh_shell_pkg="''${ssh_shell_pkg_paths[$ssh_shell_i]}"
      ssh_shell_name="''${ssh_shell_pkg_names[$ssh_shell_i]}"
      ssh_shell_root="$ssh_shell_gcroots/ssh-shell-$(basename "$ssh_shell_pkg")"
      ssh_shell_marker="$ssh_shell_skip_dir/$ssh_shell_launcher_id-$ssh_shell_i"
      ssh_shell_log="$ssh_shell_skip_dir/fetch.$$.log"
      nix-store --realise \
        --option max-jobs 0 \
        --add-root "$ssh_shell_root" \
        --indirect \
        "$ssh_shell_pkg" >/dev/null 2>"$ssh_shell_log" &
      ssh_shell_pid=$!
      ssh_shell_spin=0
      while kill -0 "$ssh_shell_pid" 2>/dev/null; do
        ssh_shell_source=
        if [ -s "$ssh_shell_log" ]; then
          while IFS= read -r ssh_shell_line; do
            case "$ssh_shell_line" in
              *" from '"*"'"*)
                ssh_shell_source=''${ssh_shell_line#* from \'}
                ssh_shell_source=''${ssh_shell_source%%\'*}
                ;;
            esac
          done < "$ssh_shell_log"
        fi
        ssh_shell_frame="''${ssh_shell_spinner[$((ssh_shell_spin % ''${#ssh_shell_spinner[@]}))]}"
        printf '\r\033[2K[%d/%d] fetching %s from %s... %s' \
          "$ssh_shell_step" "$ssh_shell_total" "$ssh_shell_name" "''${ssh_shell_source:-cache}" "$ssh_shell_frame" >&2
        ssh_shell_spin=$((ssh_shell_spin + 1))
        sleep 0.1
      done
      if wait "$ssh_shell_pid"; then
        ssh_shell_present[$ssh_shell_i]=1
        rm -f "$ssh_shell_marker" "$ssh_shell_log"
        printf '\r\033[2K' >&2
      else
        rm -f "$ssh_shell_log"
        touch "$ssh_shell_marker" 2>/dev/null || true
        printf '\r\033[2K[%d/%d] skipped %s (not in cache)\n' \
          "$ssh_shell_step" "$ssh_shell_total" "$ssh_shell_name" >&2
      fi
    done

    ssh_shell_path=
    ssh_shell_i=0
    while [ "$ssh_shell_i" -lt "$ssh_shell_total_pkgs" ]; do
      if [ -n "''${ssh_shell_present[$ssh_shell_i]:-}" ]; then
        ssh_shell_path="$ssh_shell_path''${ssh_shell_pkg_paths[$ssh_shell_i]}/bin:"
      fi
      ssh_shell_i=$((ssh_shell_i + 1))
    done

    export PATH="$ssh_shell_path$PATH"
    export IN_NIX_SHELL=impure
    ${shell.shellHook}
    exec bash -i
  '';
in
{
  options.server.sshShell = {
    enable =
      mkEnableOption "Auto-enter a session-only devShell for root on interactive SSH logins."
      // {
        default = true;
      };

    shellFile = mkOption {
      type = path;
      default = ./shell.nix;
      description = ''
        Path to a single-file expression evaluated with the host's pinned `pkgs`.
        It must return a `mkShellNoCC`-style derivation.
        Packages are substituted from the binary cache and skipped if unavailable.
      '';
    };
  };

  config = mkIf cfg.enable {
    services.openssh.settings = {
      AcceptEnv = [ "NIX_SKIP_SHELL" ];
    };

    system.activationScripts.sshShellRootCleanup.text = cleanupRoots;

    environment.etc."bashrc".text = ''
      # Conditions:
      # - EUID == 0 (root)
      # - SSH_CONNECTION is set (SSH session)
      # - stdin is a tty (interactive)
      # - Not already inside the devShell (guard by SSH_NIX_SHELL)
      # - NIX_SKIP_SHELL is not set (allows opt-out)
      if [ "''${EUID:-}" = "0" ] \
         && [ -n "''${SSH_CONNECTION:-}" ] \
         && [ -t 0 ] \
         && [ -z "''${SSH_NIX_SHELL:-}" ] \
         && [ -z "''${NIX_SKIP_SHELL:-}" ]; then
        export SSH_NIX_SHELL=1
        exec ${launcher}/bin/ssh-shell
      fi
    '';
  };
}
