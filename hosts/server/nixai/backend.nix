{
  self,
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    cli
    escapeShellArg
    mapAttrsToList
    concatStringsSep
    ;

  llama = "${pkgs.llama-cpp-vulkan}/bin/llama-server";
  models = "/var/lib/llama-cpp/models";

  mkLLamaCppCmd = extra: llama + " " + args (base // extra);
  optionFormat = name: {
    option = "--${name}";
    sep = null;
    explicitBool = false;
    formatArg = v: if builtins.isString v then v else toString v;
  };
  args = cli.toCommandLineShell optionFormat;
  base = {
    host = "127.0.0.1";
    port = "\${PORT}";
    n-gpu-layers = "all";
    threads = 8;
    flash-attn = "on";
    no-webui = true;
  };

  gguf = f: "${models}/${f.dest}";
  hf = repo: file: "https://huggingface.co/${repo}/resolve/main/${file}";
  files = {
    qwen = {
      url = hf "unsloth/Qwen3.6-35B-A3B-GGUF" "Qwen3.6-35B-A3B-UD-Q2_K_XL.gguf";
      dest = "Qwen3.6-35B-A3B-UD-Q2_K_XL.gguf";
    };
    lfm3 = {
      url = hf "LiquidAI/LFM3-1.7B-GGUF" "LFM3-1.7B-Q4_K_M.gguf";
      dest = "lfm3-1.7b/LFM3-1.7B-Q4_K_M.gguf";
    };
    edit = {
      url = hf "sweepai/sweep-next-edit-1.5B" "sweep-next-edit-1.5b.q8_0.v2.gguf";
      dest = "sweep-next-edit/sweep-next-edit-1.5b.q8_0.v2.gguf";
    };
    editDraft = {
      url = hf "sweepai/sweep-next-edit-0.5B" "sweep-next-edit-0.5b.q8_0.gguf";
      dest = "sweep-next-edit/sweep-next-edit-0.5b.q8_0.gguf";
    };
    audio = {
      url = hf "LiquidAI/LFM3-Audio-2B-GGUF" "LFM3-Audio-2B-Q4_K_M.gguf";
      dest = "lfm3-audio/LFM3-Audio-2B-Q4_K_M.gguf";
    };
    audioMmproj = {
      url = hf "LiquidAI/LFM3-Audio-2B-GGUF" "mmproj-LFM3-Audio-2B-Q4_K_M.gguf";
      dest = "lfm3-audio/mmproj-LFM3-Audio-2B-Q4_K_M.gguf";
    };
    omni = {
      url = hf "LiquidAI/LFM3-Omni-2B-GGUF" "LFM3-Omni-2B-Q4_K_M.gguf";
      dest = "lfm3-omni/LFM3-Omni-2B-Q4_K_M.gguf";
    };
    omniMmproj = {
      url = hf "LiquidAI/LFM3-Omni-2B-GGUF" "mmproj-LFM3-Omni-2B-Q4_K_M.gguf";
      dest = "lfm3-omni/mmproj-LFM3-Omni-2B-Q4_K_M.gguf";
    };
    d1 = {
      url = hf "LiquidAI/d1-Omni-2B-GGUF" "d1-Omni-2B-Q8_0.gguf";
      dest = "d1-omni/d1-Omni-2B-Q8_0.gguf";
    };
    d1Mmproj = {
      url = hf "LiquidAI/d1-Omni-2B-GGUF" "mmproj-d1-Omni-2B-Q8_0.gguf";
      dest = "d1-omni/mmproj-d1-Omni-2B-Q8_0.gguf";
    };
    embed = {
      url = hf "Qwen/Qwen3-Embedding-0.6B-GGUF" "Qwen3-Embedding-0.6B-Q8_0.gguf";
      dest = "embed/Qwen3-Embedding-0.6B-Q8_0.gguf";
    };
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
      mapAttrsToList (_: f: "fetch ${escapeShellArg f.url} ${escapeShellArg (gguf f)}") files
    )}
  '';
in
{
  services.llama-swap = {
    enable = true;
    listenAddress = "0.0.0.0";
    # Upstream validates the config at build time by running `llama-swap -validate`
    # inside the build sandbox, where `store.path` (/var/lib/llama-swap) does not
    # exist, so the derivation fails with "store.path: directory ... is not
    # writable". The service parses the same config at startup and fails fast, so
    # build-time validation buys nothing here.
    validateConfigFile = false;

    settings = {
      healthCheckTimeout = 900;
      globalTTL = 300;
      logLevel = "info";
      logTimeFormat = "rfc3339";
      store.path = "/var/lib/llama-swap/llama-swap.db";

      performance = {
        every = "15s";
        monitors = [
          { use = "sysmon"; }
          { use = "sysfs"; }
        ];
      };

      groups = {
        chat = {
          swap = true;
          exclusive = false;
          members = [ "qwen3.6-35b" ];
        };
        edit = {
          swap = false;
          exclusive = false;
          members = [ "sweep-next-edit" ];
        };
        embed = {
          swap = false;
          exclusive = false;
          members = [ "qwen3-embed-0.6b" ];
        };
        multimodal = {
          swap = true;
          exclusive = false;
          members = [
            "lfm3-audio"
            "lfm3-omni"
          ];
        };
        pinned = {
          swap = false;
          exclusive = false;
          members = [ "d1-omni" ];
        };
      };

      models = {
        "qwen3.6-35b" = {
          name = "Qwen3.6 35B-A3B";
          aliases = [ "qwen" ];
          ttl = 900;
          cmd = mkLLamaCppCmd {
            model = gguf files.qwen;
            alias = "qwen3.6-35b";
            cpu-moe = true;
            threads-batch = 8;
            ctx-size = 16384;
            ubatch-size = 512;
            cache-type-k = "q8_0";
            cache-type-v = "q8_0";
            jinja = true;
            metrics = true;
          };
        };

        "lfm3-1.7b" = {
          name = "LFM3 1.7B";
          aliases = [
            "lfm3"
            "fast"
          ];
          cmd = mkLLamaCppCmd {
            model = gguf files.lfm3;
            alias = "lfm3-1.7b";
            ctx-size = 32768;
            jinja = true;
          };
        };

        "lfm3-audio" = {
          name = "LFM3 Audio 2B";
          cmd = mkLLamaCppCmd {
            model = gguf files.audio;
            mmproj = gguf files.audioMmproj;
            alias = "lfm3-audio";
            ctx-size = 8192;
            repeat-penalty = "1.1";
            repeat-last-n = 2048;
            jinja = true;
          };
          capabilities = {
            "in" = [
              "text"
              "audio"
            ];
            out = [
              "text"
              "audio"
            ];
            voices = [
              "female"
              "male"
            ];
          };
        };

        "lfm3-omni" = {
          name = "LFM3 Omni 2B";
          cmd = mkLLamaCppCmd {
            model = gguf files.omni;
            mmproj = gguf files.omniMmproj;
            alias = "lfm3-omni";
            ctx-size = 16384;
            repeat-penalty = "1.1";
            repeat-last-n = 2048;
            jinja = true;
          };
          capabilities = {
            "in" = [
              "text"
              "audio"
              "image"
              "video"
            ];
            out = [
              "text"
              "audio"
            ];
          };
        };

        "d1-omni" = {
          name = "d1 Omni 2B";
          ttl = 0;
          cmd = mkLLamaCppCmd {
            model = gguf files.d1;
            mmproj = gguf files.d1Mmproj;
            alias = "d1-omni";
            ctx-size = 16384;
            # lfm2-d1-omni evaluates the whole prompt in one batch
            batch-size = 4096;
            ubatch-size = 4096;
          };
          capabilities = {
            "in" = [
              "text"
              "audio"
              "image"
              "video"
            ];
            out = [ "decisions" ];
          };
        };

        "sweep-next-edit" = {
          name = "Sweep Next Edit 1.5B";
          aliases = [ "sweep" ];
          cmd = mkLLamaCppCmd {
            model = gguf files.edit;
            alias = "sweep-next-edit";
            ctx-size = 8192;
            model-draft = gguf files.editDraft;
            n-gpu-layers-draft = "all";
            jinja = true;
          };
        };

        "qwen3-embed-0.6b" = {
          name = "Qwen3 Embedding 0.6B";
          aliases = [ "embed" ];
          cmd = mkLLamaCppCmd {
            model = gguf files.embed;
            alias = "qwen3-embed-0.6b";
            ctx-size = 8192;
            embeddings = true;
            pooling = "last";
          };
          capabilities = {
            embeddings = true;
            context = 8192;
          };
        };
      };
    };
  };

  server = {
    proxy.virtualHosts.inference = {
      ports = [ config.services.llama-swap.port ];
      extraConfig = ''
        reverse_proxy localhost:${toString config.services.llama-swap.port}
      '';
    };

    monitoring.scrapeConfigs.llama-swap = {
      host = "inference.${self.data.site.domain}";
      port = 443;
      scheme = "https";
      metrics_path = "/metrics";
    };
  };

  systemd.services = {
    llama-models-prefetch = {
      description = "Prefetch models for llama.cpp";
      wantedBy = [ "multi-user.target" ];
      before = [ "llama-swap.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = prefetch;
      };
    };

    llama-swap = {
      wants = [ "llama-models-prefetch.service" ];
      after = [ "llama-models-prefetch.service" ];
      serviceConfig = {
        StateDirectory = "llama-swap";
        SupplementaryGroups = [
          "video"
          "render"
        ];
      };
    };
  };
}
