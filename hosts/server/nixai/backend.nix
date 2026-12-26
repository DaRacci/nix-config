{
  self,
  config,
  pkgs,
  ...
}:
{
  ai.inference = {
    enable = true;
    package = pkgs.llama-cpp-vulkan;

    files = {
      qwen = {
        repo = "unsloth/Qwen3.6-35B-A3B-GGUF";
        file = "Qwen3.6-35B-A3B-UD-Q2_K_XL.gguf";
        dest = "Qwen3.6-35B-A3B-UD-Q2_K_XL.gguf";
      };
      lfm3 = {
        repo = "LiquidAI/LFM3-1.7B-GGUF";
        file = "LFM3-1.7B-Q4_K_M.gguf";
        dest = "lfm3-1.7b/LFM3-1.7B-Q4_K_M.gguf";
      };
      edit = {
        repo = "sweepai/sweep-next-edit-1.5B";
        file = "sweep-next-edit-1.5b.q8_0.v2.gguf";
        dest = "sweep-next-edit/sweep-next-edit-1.5b.q8_0.v2.gguf";
      };
      editDraft = {
        repo = "sweepai/sweep-next-edit-0.5B";
        file = "sweep-next-edit-0.5b.q8_0.gguf";
        dest = "sweep-next-edit/sweep-next-edit-0.5b.q8_0.gguf";
      };
      audio = {
        repo = "LiquidAI/LFM3-Audio-2B-GGUF";
        file = "LFM3-Audio-2B-Q4_K_M.gguf";
        dest = "lfm3-audio/LFM3-Audio-2B-Q4_K_M.gguf";
      };
      audioMmproj = {
        repo = "LiquidAI/LFM3-Audio-2B-GGUF";
        file = "mmproj-LFM3-Audio-2B-Q4_K_M.gguf";
        dest = "lfm3-audio/mmproj-LFM3-Audio-2B-Q4_K_M.gguf";
      };
      omni = {
        repo = "LiquidAI/LFM3-Omni-2B-GGUF";
        file = "LFM3-Omni-2B-Q4_K_M.gguf";
        dest = "lfm3-omni/LFM3-Omni-2B-Q4_K_M.gguf";
      };
      omniMmproj = {
        repo = "LiquidAI/LFM3-Omni-2B-GGUF";
        file = "mmproj-LFM3-Omni-2B-Q4_K_M.gguf";
        dest = "lfm3-omni/mmproj-LFM3-Omni-2B-Q4_K_M.gguf";
      };
      d1 = {
        repo = "LiquidAI/d1-Omni-2B-GGUF";
        file = "d1-Omni-2B-Q8_0.gguf";
        dest = "d1-omni/d1-Omni-2B-Q8_0.gguf";
      };
      d1Mmproj = {
        repo = "LiquidAI/d1-Omni-2B-GGUF";
        file = "mmproj-d1-Omni-2B-Q8_0.gguf";
        dest = "d1-omni/mmproj-d1-Omni-2B-Q8_0.gguf";
      };
      embed = {
        repo = "Qwen/Qwen3-Embedding-0.6B-GGUF";
        file = "Qwen3-Embedding-0.6B-Q8_0.gguf";
        dest = "embed/Qwen3-Embedding-0.6B-Q8_0.gguf";
      };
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
        model = "qwen";
        args = {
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
        model = "lfm3";
        args = {
          alias = "lfm3-1.7b";
          ctx-size = 32768;
          jinja = true;
        };
      };

      "lfm3-audio" = {
        name = "LFM3 Audio 2B";
        model = "audio";
        mmproj = "audioMmproj";
        args = {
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
        model = "omni";
        mmproj = "omniMmproj";
        args = {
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
        model = "d1";
        mmproj = "d1Mmproj";
        args = {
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
        model = "edit";
        modelDraft = "editDraft";
        args = {
          alias = "sweep-next-edit";
          ctx-size = 8192;
          n-gpu-layers-draft = "all";
          jinja = true;
        };
      };

      "qwen3-embed-0.6b" = {
        name = "Qwen3 Embedding 0.6B";
        aliases = [ "embed" ];
        model = "embed";
        args = {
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

    settings = {
      globalTTL = 300;
      performance = {
        every = "15s";
        monitors = [
          { use = "sysmon"; }
          { use = "sysfs"; }
        ];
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
      # FIXME:Enable fleet mTLS once llama-swap metrics gets a dedicated nixio Caddy mTLS vhost.
      mtls = false;
    };
  };
}
