{
  pkgs,
  ...
}:
{
  ai.inference = {
    enable = true;
    package = pkgs.llama-cpp;

    files = {
      lfm3 = {
        repo = "LiquidAI/LFM3-1.7B-GGUF";
        file = "LFM3-1.7B-Q8_0.gguf";
        dest = "lfm3-1.7b/LFM3-1.7B-Q8_0.gguf";
      };
      omni = {
        repo = "LiquidAI/LFM3-Omni-2B-GGUF";
        file = "LFM3-Omni-2B-Q8_0.gguf";
        dest = "lfm3-omni/LFM3-Omni-2B-Q8_0.gguf";
      };
      omniMmproj = {
        repo = "LiquidAI/LFM3-Omni-2B-GGUF";
        file = "mmproj-LFM3-Omni-2B-Q8_0.gguf";
        dest = "lfm3-omni/mmproj-LFM3-Omni-2B-Q8_0.gguf";
      };
      edit = {
        repo = "Cyanophyte/sweep-next-edit-v2-7B-Q8_0-GGUF";
        file = "sweep-next-edit-v2-7b-q8_0.gguf";
        dest = "sweep-next-edit-v2/sweep-next-edit-v2-7b-q8_0.gguf";
      };
      museGlimmer = {
        repo = "oracomputing/Muse-Glimmer-1.5-30B-Ora-GGUF";
        file = "Muse-Glimmer-1.5-30B-Ora-3.1bpw.gguf";
        dest = "muse-glimmer/Muse-Glimmer-1.5-30B-Ora-3.1bpw.gguf";
      };
      museGlimmerDraft = {
        repo = "oracomputing/Muse-Glimmer-1.5-30B-Ora-GGUF";
        file = "dflash-Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf";
        dest = "muse-glimmer/dflash-Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf";
      };
    };

    groups = {
      lfm = {
        swap = false;
        members = [
          "lfm3-1.7b"
          "lfm3-omni"
        ];
      };
      lorg = {
        swap = true;
        members = [
          "sweep-next-edit"
          "muse-glimmer-1.5-30b"
        ];
      };
    };

    models = {
      "lfm3-1.7b" = {
        name = "LFM3 1.7B";
        aliases = [
          "lfm3"
          "fast"
        ];
        model = "lfm3";
        args = {
          alias = "lfm3-1.7b";
          ctx-size = 262144;
          parallel = 4;
          kv-unified = true;
          cache-type-k = "q8_0";
          cache-type-v = "q8_0";
          temp = "0.1";
          top-k = 50;
          repeat-penalty = "1.1";
          jinja = true;
        };
      };

      "lfm3-omni" = {
        name = "LFM3 Omni 2B";
        model = "omni";
        mmproj = "omniMmproj";
        args = {
          alias = "lfm3-omni";
          ctx-size = 32768;
          parallel = 4;
          kv-unified = true;
          reasoning = "off";
          temp = "0.0";
          repeat-penalty = "1.0";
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

      sweep-next-edit = {
        name = "Sweep Next Edit v2 7B Q8";
        aliases = [ "sweep" ];
        ttl = 1800;
        model = "edit";
        args = {
          alias = "sweep-next-edit";
          ctx-size = 32768;
          parallel = 4;
          kv-unified = true;
          temp = "0.0";
          repeat-penalty = "1.0";
          n-predict = 1024;
          jinja = true;
        };
      };

      "muse-glimmer-1.5-30b" = {
        name = "Muse Glimmer 1.5 30B Ora 3.1bpw";
        aliases = [ "muse-glimmer" ];
        ttl = 1800;
        model = "museGlimmer";
        modelDraft = "museGlimmerDraft";
        args = {
          alias = "muse-glimmer-1.5-30b";
          ctx-size = 262144;
          parallel = 4;
          kv-unified = true;
          cache-type-k = "q8_0";
          cache-type-v = "q5_1";
          temp = "1.0";
          top-p = "0.95";
          top-k = 64;
          spec-type = "draft-dflash";
          spec-draft-n-max = 4;
          n-gpu-layers-draft = "all";
          jinja = true;
        };
      };
    };

    settings.globalTTL = 900;
  };

  services.llama-swap = {
    port = 11434;
    openFirewall = true;
  };
}
