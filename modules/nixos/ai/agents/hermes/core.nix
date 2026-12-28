{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    getExe
    mapAttrsToList
    mkAfter
    mkIf
    mkOption
    types
    unique
    ;
  inherit (types)
    attrsOf
    str
    submodule
    ;
  inherit (import "${self}/modules/fragments/ai/models/lib.nix" { inherit lib; })
    mapFallbacks
    providerBaseUrls
    providerName
    resolveChain
    ;

  cfg = config.services.ai-agent;
  models = config.ai.models;
  hermes = config.services.hermes-agent;

  homeFileType = submodule {
    options = {
      content = mkOption {
        type = str;
        description = "Contents written to the file inside the container shell home.";
      };
      mode = mkOption {
        type = str;
        default = "0644";
        description = "File mode applied on activation.";
      };
    };
  };

  homeDest = path: "${hermes.stateDir}/home/${path}";
  homeDirs = unique (mapAttrsToList (path: _: dirOf (homeDest path)) cfg.homeFiles);

  primaryChain = resolveChain models.primary;
  visionChain = resolveChain models.vision;
  compressionChain = resolveChain models.compression;
  simpletonChain = resolveChain models.simpleton;
  brainsChain = resolveChain models.brains;

  auxiliaryModel = chain: {
    provider = providerName "hermes" chain.primary.provider;
    inherit (chain.primary) model;
    fallback_chain = mapFallbacks "hermes" chain.fallbacks;
  };
in
{
  options.services.ai-agent.homeFiles = mkOption {
    type = attrsOf homeFileType;
    default = { };
    description = "Files to install into the container's shell home.";
  };

  config = mkIf cfg.enable {
    services = {
      hermes-agent = {
        enable = true;
        package = pkgs.hermes-agent;
        container.enable = true;

        extraDependencyGroups = [
          "acp"
          "messaging"
          "voice"
          "youtube"
        ];

        environment = {
          BASH_ENV = "/home/hermes/.bashrc";
          HOME = "/home/hermes"; # For some reason this is getting set to /var/lib/hermes inside the container
          SUDO_PASSWORD = ""; # Container has no password but still prompts, this disables the prompt.
        };

        inherit (cfg) settings;
      };

      ai-agent.settings = {
        gateway = {
          multiplex_profiles = true;
        };

        model = {
          provider = providerName "hermes" primaryChain.primary.provider;
          base_url = providerBaseUrls.${primaryChain.primary.provider};
          default = primaryChain.primary.model;
        };

        fallback_providers = mapFallbacks "hermes" primaryChain.fallbacks;

        toolsets = [ "all" ];
        checkpoints.enabled = true;
        code_execution.mode = "project";

        plugins.enabled = [
          # Builtins
          "security-guidance"
          "disk-cleanup"
        ];

        cron = {
          script_timeout_seconds = 3600;
          wrap_response = true;
        };

        curator = {
          enabled = true;
          interval_hours = 24 * 7;
          min_idle_hours = 2;
          stale_after_days = 30;
          archive_after_days = 90;
          consolidate = true;
          prune_builtins = true;
        };

        agent = {
          # this just breaks so much.
          verify_on_stop = false;

          max_turns = 150;
          gateway_timeout = 1800;
          restart_drain_timeout = 180;
          api_max_retries = 3;
          tool_use_enforcement = "auto";
          gateway_timeout_warning = 900;
          gateway_notify_interval = 180;
          gateway_auto_continue_freshness = 3600;
          image_input_mode = "auto";
        };

        auxiliary = {
          approval = auxiliaryModel simpletonChain;
          compression = auxiliaryModel compressionChain;
          curator = auxiliaryModel simpletonChain;
          session_search = auxiliaryModel simpletonChain;
          title_generation = auxiliaryModel compressionChain;
          triage_specifier = auxiliaryModel brainsChain;
          vision = auxiliaryModel visionChain;
        };

        delegation = {
          max_concurrent_children = 24;
          max_spawn_depth = 3;
          provider = providerName "hermes" primaryChain.primary.provider;
          inherit (primaryChain.primary) model;
          fallback_providers = mapFallbacks "hermes" primaryChain.fallbacks;
        };

        terminal = {
          backend = "local";
          container_persistent = true;
          persistent_shell = true;
        };

        compression = {
          enabled = true;
          tail_mode = "lean";
          idle_compact_after_seconds = 1800;
        };

        display = {
          resume_display = "full";
          busy_input_mode = "steer";
          tui_auto_resume_recent = true;
          bell_on_complete = true;
          show_reasoning = true;
          streaming = true;
          final_response_markdown = "strip";
          persistent_output = true;
          inline_diffs = true;
          show_cost = true;
          skin = "slate";
          language = "en";
          tool_progress = "all";
        };

        sessions = {
          auto_archive = true;
          auto_archive_days = 7;
        };

        streaming = {
          enabled = true;
          transport = "edit";
        };

        memory = {
          memory_enabled = !cfg.memory.enable;
          user_profile_enabled = !cfg.memory.enable;
        };

        privacy.redact_pii = true;

        security = {
          redact_secrets = true;
          tirith_enabled = true;
          tirith_path = getExe pkgs.tirith;
          tirith_timeout = 5;
          tirith_fail_open = false;
        };

        approvals = {
          mode = "smart";
          timeout = 60;
          cron_mode = "deny";
          mcp_reload_confirm = true;
        };
      };
    };

    # The gateway client refuses a control directory another user can write
    # (home_mode_unsafe in hermes_cli/gateway_runtime_discovery.py), while the
    # upstream module creates this one 2770 so container hostUsers can share it.
    # `z` and not `d`: tmpfiles drops a second `d` line for a path that exists.
    systemd.tmpfiles.rules = mkAfter (
      [
        "z ${hermes.stateDir}/.hermes 0750 ${hermes.user} ${hermes.group} - -"
      ]
      ++ map (dir: "d ${dir} 0755 ${hermes.user} ${hermes.group} - -") homeDirs
      ++ mapAttrsToList (
        path: file:
        "C ${homeDest path} ${file.mode} ${hermes.user} ${hermes.group} - ${pkgs.writeText "hermes-home-${baseNameOf path}" file.content}"
      ) cfg.homeFiles
    );
  };
}
