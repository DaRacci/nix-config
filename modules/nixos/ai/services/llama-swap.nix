{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (builtins)
    hasAttr
    isString
    ;
  inherit (lib)
    cli
    concatStringsSep
    escapeShellArg
    getExe'
    mapAttrs
    mapAttrsToList
    mkDefault
    mkEnableOption
    mkIf
    mkOption
    optionalAttrs
    recursiveUpdate
    types
    ;

  cfg = config.ai.inference;

  llama = getExe' cfg.package "llama-server";
  gguf = f: "${cfg.modelsDir}/${f.dest}";
  resolveFile = v: if hasAttr v cfg.files then gguf cfg.files.${v} else v;

  fileUrl =
    f: if f.url != null then f.url else "https://huggingface.co/${f.repo}/resolve/main/${f.file}";

  optionFormat = name: {
    option = "--${name}";
    sep = null;
    explicitBool = false;
    formatArg = v: if isString v then v else toString v;
  };
  toArgs = cli.toCommandLineShell optionFormat;

  mkCmd =
    name: m:
    if m.model == null then
      throw "ai.inference.models.${name}.model is required when cmd is not set"
    else
      llama
      + " "
      + toArgs (
        cfg.baseArgs
        // m.args
        // {
          model = resolveFile m.model;
        }
        // optionalAttrs (m.mmproj != null) {
          mmproj = resolveFile m.mmproj;
        }
        // optionalAttrs (m.modelDraft != null) {
          model-draft = resolveFile m.modelDraft;
        }
      );

  mkModel =
    name: m:
    {
      cmd = if m.cmd != null then m.cmd else mkCmd name m;
    }
    // optionalAttrs (m.name != null) {
      inherit (m) name;
    }
    // optionalAttrs (m.aliases != [ ]) {
      inherit (m) aliases;
    }
    // optionalAttrs (m.ttl != null) {
      inherit (m) ttl;
    }
    // optionalAttrs (m.capabilities != { }) {
      inherit (m) capabilities;
    };

  prefetch = pkgs.writeShellScript "llama-models-prefetch" ''
    set -eu
    fetch() {
      url=$1; dest=$2
      if [ -s "$dest" ]; then
        echo "have $(basename "$dest")"
        return 0
      fi
      mkdir -p "$(dirname "$dest")"
      echo "fetching $(basename "$dest")"
      ${pkgs.curl}/bin/curl -fL --retry 3 --retry-delay 5 -C - -o "$dest.part" "$url"
      mv "$dest.part" "$dest"
    }

    ${concatStringsSep "\n" (
      mapAttrsToList (_: f: "fetch ${escapeShellArg (fileUrl f)} ${escapeShellArg (gguf f)}") cfg.files
    )}
  '';
in
{
  options.ai.inference = {
    enable = mkEnableOption "local llama.cpp inference via llama-swap";

    package = mkOption {
      type = types.package;
      default = pkgs.llama-cpp;
      description = "llama.cpp package providing llama-server.";
    };

    modelsDir = mkOption {
      type = types.str;
      default = "/var/lib/llama-cpp/models";
      description = "Directory where GGUF model files are stored.";
    };

    stateDirectory = mkOption {
      type = types.str;
      default = "llama-swap";
      description = "systemd StateDirectory for llama-swap.";
    };

    storePath = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "llama-swap store.path. Defaults to /var/lib/llama-swap/llama-swap.db when stateDirectory is llama-swap.";
    };

    gpuGroups = mkOption {
      type = types.listOf types.str;
      default = [
        "video"
        "render"
      ];
      description = "Supplementary groups for GPU device access.";
    };

    baseArgs = mkOption {
      type = types.attrsOf types.anything;
      default = {
        host = "127.0.0.1";
        port = "\${PORT}";
        n-gpu-layers = "all";
        threads = 8;
        flash-attn = "on";
        no-webui = true;
      };
      description = "Arguments passed to every llama-server invocation.";
    };

    files = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            url = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Direct download URL. Overrides repo and file.";
            };

            repo = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "HuggingFace repository, e.g. unsloth/Qwen3.6-35B-A3B-GGUF.";
            };

            file = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "File path inside the HuggingFace repository.";
            };

            dest = mkOption {
              type = types.str;
              description = "Destination path relative to modelsDir.";
            };
          };
        }
      );
      default = { };
      description = "GGUF files to prefetch. Keys are referenced by model options.";
    };

    models = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            name = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Display name for the model.";
            };

            aliases = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Additional model aliases.";
            };

            ttl = mkOption {
              type = types.nullOr types.int;
              default = null;
              description = "Model TTL in seconds. Omit to use globalTTL.";
            };

            model = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Key in ai.inference.files or absolute path. Required unless cmd is set.";
            };

            mmproj = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Key in ai.inference.files or absolute path for the multimodal projector.";
            };

            modelDraft = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Key in ai.inference.files or absolute path for the draft model.";
            };

            args = mkOption {
              type = types.attrsOf types.anything;
              default = { };
              description = "Additional llama-server arguments.";
            };

            capabilities = mkOption {
              type = types.attrsOf types.anything;
              default = { };
              description = "llama-swap model capabilities.";
            };

            cmd = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Full llama-server command override.";
            };
          };
        }
      );
      default = { };
      description = "llama-swap model definitions.";
    };

    groups = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            swap = mkOption {
              type = types.bool;
              default = true;
              description = "Whether models in the group swap each other.";
            };

            exclusive = mkOption {
              type = types.bool;
              default = false;
              description = "Whether the group runs exclusively.";
            };

            members = mkOption {
              type = types.listOf types.str;
              description = "Model names in the group.";
            };
          };
        }
      );
      default = { };
      description = "llama-swap model groups.";
    };

    settings = mkOption {
      type = types.attrsOf types.anything;
      default = { };
      description = "Extra llama-swap settings merged over generated defaults.";
    };
  };

  config = mkIf cfg.enable {
    assertions = mapAttrsToList (name: f: {
      assertion = f.url != null || (f.repo != null && f.file != null);
      message = "ai.inference.files.${name} must set url or both repo and file.";
    }) cfg.files;

    services.llama-swap = {
      enable = true;
      listenAddress = mkDefault "[::]";
      validateConfigFile = mkDefault false;

      settings = recursiveUpdate {
        healthCheckTimeout = 900;
        globalTTL = 300;
        logLevel = "info";
        logTimeFormat = "rfc3339";
        store.path =
          if cfg.storePath != null then cfg.storePath else "/var/lib/${cfg.stateDirectory}/llama-swap.db";
        groups = cfg.groups;
        models = mapAttrs mkModel cfg.models;
      } cfg.settings;
    };

    systemd.services.llama-models-prefetch = {
      description = "Prefetch models for llama.cpp";
      wantedBy = [ "multi-user.target" ];
      before = [ "llama-swap.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = prefetch;
      };
    };

    systemd.services.llama-swap = {
      wants = [ "llama-models-prefetch.service" ];
      after = [ "llama-models-prefetch.service" ];
      serviceConfig = {
        StateDirectory = cfg.stateDirectory;
        SupplementaryGroups = cfg.gpuGroups;
      };
    };
  };
}
