{
  inputs,
  config,
  lib,
  pkgs,
  importExternals ? true,
  ...
}:
let
  inherit (lib)
    escapeShellArg
    literalExpression
    mkBefore
    mkEnableOption
    mkIf
    mkOption
    optional
    types
    ;
  inherit (types)
    int
    listOf
    path
    str
    ;

  cfg = config.server.sshGuard;
  auditFifo = "/run/ssh-guard/audit.fifo";
  ruleSet = import ./rules.nix {
    inherit config lib pkgs;
    inherit (cfg)
      endpoints
      tailRoots
      lsRoots
      catRoots
      ;
  };

  auditRelay = pkgs.writeShellApplication {
    name = "ssh-guard-audit-relay";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      set -euo pipefail

      action="$1"
      fifo="$2"
      log="$3"

      case "$action" in
        setup)
          install -d -m 0755 "$(dirname "$fifo")"
          if [ ! -p "$fifo" ]; then
            rm -f "$fifo"
            mkfifo -m 0622 "$fifo"
          fi
          chown root:root "$fifo"
          chmod 0622 "$fifo"
          touch "$log"
          chown root:root "$log"
          chmod 0600 "$log"
          ;;
        run)
          while true; do
            while IFS= read -r line; do
              printf '%s\\n' "$line" >> "$log"
            done < "$fifo"
          done
          ;;
      esac
    '';
  };
in
{
  imports = optional importExternals inputs.ssh-guard.nixosModules.default;

  options.server.sshGuard = {
    enable = mkEnableOption "the read-only ssh-guard observer account" // {
      default = config.host.device.role == "server";
      defaultText = literalExpression ''config.host.device.role == "server"'';
    };

    user = mkOption {
      type = str;
      default = "sysops";
      description = "Account forced through the guard.";
    };

    authorizedKeyFiles = mkOption {
      type = listOf path;
      default = [ ./authorized-key.pub ];
      description = "Public keys allowed to log in as {option}`server.sshGuard.user`.";
    };

    extraGroups = mkOption {
      type = listOf str;
      default = [ ];
      description = "Extra groups for the account; read-only ones only.";
      example = [ "caddy" ];
    };

    tailRoots = mkOption {
      type = listOf str;
      default = [ ];
      description = "Path prefixes the `tail` command may read. Empty disables it.";
      example = [ "/var/log/caddy" ];
    };

    lsRoots = mkOption {
      type = listOf str;
      default = [ ];
      description = "Extra path prefixes the `ls` command may list, on top of the defaults.";
    };

    catRoots = mkOption {
      type = listOf str;
      default = [ ];
      description = "Extra path prefixes `cat` may read, on top of the defaults.";
      example = [ "/etc/caddy" ];
    };

    endpoints = mkOption {
      type = listOf str;
      default = [ ];
      description = "Exact URLs the `curl` command may request. Empty disables it.";
      example = [ "http://127.0.0.1:9090/-/healthy" ];
    };

    extraRules = mkOption {
      type = listOf types.attrs;
      default = [ ];
      description = "Host-specific rules appended to the observer profile.";
    };

    auditLog = mkOption {
      type = str;
      default = "/var/log/ssh-guard-audit.log";
      description = "Root-owned file audit events are appended to.";
    };

    maxReadBytes = mkOption {
      type = int;
      default = 1048576;
      description = "Maximum bytes a `cat` action will emit.";
    };

    maxTailLines = mkOption {
      type = int;
      default = 2000;
      description = "Hard cap on `log` line counts.";
    };
  };

  config = mkIf cfg.enable {
    # Extended by host definitions; mkForce replaces them.
    server.sshGuard.lsRoots = [ "/var/lib" ];
    server.sshGuard.catRoots = [ "/nix/store" ];

    assertions = [
      {
        assertion = cfg.authorizedKeyFiles != [ ];
        message = "`server.sshGuard.authorizedKeyFiles` is empty, leaving the account unusable.";
      }
    ];

    users.groups.${cfg.user} = { };

    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.user;
      home = "/run/${cfg.user}";
      createHome = true;
      # ssh-guard runs the forced command through the login shell.
      shell = pkgs.bash;
      extraGroups = [ "systemd-journal" ] ++ cfg.extraGroups;
      openssh.authorizedKeys.keyFiles = cfg.authorizedKeyFiles;
    };

    services.ssh-guard = {
      enable = true;

      settings = {
        global = {
          audit_log = auditFifo;
          audit_format = "json";
          log_tag = "ssh-guard";
          max_read_bytes = cfg.maxReadBytes;
          max_tail_lines = cfg.maxTailLines;
          default_tail_lines = 200;
        };

        inherit (ruleSet) root_sets flag_groups contracts;
      };

      profiles.${cfg.user} = {
        users = [ cfg.user ];
        settings = {
          rules = ruleSet.rules ++ cfg.extraRules;
        };
      };
    };

    # Upstream also emits an `f` line for this path; the FIFO rule must run first.
    systemd.tmpfiles.rules = mkBefore [
      "d ${builtins.dirOf auditFifo} 0755 root root - -"
      "p ${auditFifo} 0622 root root - -"
    ];

    systemd.services.ssh-guard-audit = {
      description = "Relay ssh-guard audit events into a root-only log";
      wantedBy = [ "multi-user.target" ];
      after = [ "systemd-tmpfiles-setup.service" ];
      before = [ "sshd.service" ];
      serviceConfig = {
        ExecStartPre = "${auditRelay} setup ${escapeShellArg auditFifo} ${escapeShellArg cfg.auditLog}";
        ExecStart = "${auditRelay} run ${escapeShellArg auditFifo} ${escapeShellArg cfg.auditLog}";
        Restart = "always";
        RestartSec = "1s";
      };
    };
  };
}
