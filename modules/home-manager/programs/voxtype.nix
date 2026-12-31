{
  osConfig ? null,
  inputs,
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    escapeShellArg
    getExe
    literalExpression
    mkEnableOption
    mkIf
    mkOption
    optional
    optionalAttrs
    recursiveUpdate
    types
    elem
    ;
  inherit (types)
    anything
    attrsOf
    bool
    enum
    nullOr
    package
    str
    ;

  cfg = config.programs.voxtype;
  upstream = inputs.voxtype.packages.${pkgs.stdenv.hostPlatform.system};

  # TODO:Drop once upstream updates input
  # System nixpkgs dropped oniguruma from onnxruntime's propagated inputs.
  # Add it to the unwrapped variant so `onig_sys` can find its pkg-config file.
  variant =
    wrapper: unwrapped:
    upstream.${wrapper}.overrideAttrs (_: {
      paths = [
        (upstream.${unwrapped}.overrideAttrs (old: {
          buildInputs = (old.buildInputs or [ ]) ++ [
            pkgs.oniguruma
            pkgs.sqlite
          ];
        }))
      ];
    });

  graphics = if osConfig == null then { } else osConfig.hardware.graphics or { };

  # Prefer an AMD iGPU for Voxtype, so its model stays off the NVIDIA VRAM pool when both are present.
  useAmd =
    (graphics.hasIntegratedAmd or false)
    || (!(graphics.hasNvidia or false) && (graphics.hasAmd or false));

  onnxEngines = [
    "parakeet"
    "moonshine"
    "sensevoice"
    "paraformer"
    "dolphin"
    "omnilingual"
  ];

  osdPackage = upstream.osd-gtk4.overrideAttrs (old: {
    buildInputs = (old.buildInputs or [ ]) ++ [
      pkgs.oniguruma
      pkgs.sqlite
    ];
  });

  defaultPackage =
    if elem cfg.engine onnxEngines then
      if useAmd then
        variant "onnx-migraphx" "voxtype-onnx-migraphx-unwrapped"
      else if (graphics.hasNvidia or false) then
        variant "onnx-cuda" "voxtype-onnx-cuda-unwrapped"
      else
        variant "onnx" "voxtype-onnx-unwrapped"
    else if cfg.engine == "whisper" then
      if useAmd then
        variant "rocm" "voxtype-rocm-unwrapped"
      else if (graphics.hasNvidia or false) then
        variant "vulkan" "voxtype-vulkan-unwrapped"
      else
        variant "default" "voxtype-unwrapped"
    else
      variant "onnx" "voxtype-onnx-unwrapped";

  # Voxtype 2.0 removed ONNX Runtime and runs Parakeet on native GGUF
  # checkpoints, refusing the 1.x ONNX model names at runtime. The GGUF
  # checkpoints only exist from 2.0 on, so name the model for the version the
  # `voxtype` input pins.
  parakeetModel =
    if lib.versionAtLeast upstream.voxtype-unwrapped.version "2.0" then
      "parakeet-tdt-0.6b-v3-Q8_0.gguf"
    else
      "parakeet-tdt-0.6b-v3";

  defaultModel = if cfg.engine == "parakeet" then parakeetModel else null;

  settings =
    recursiveUpdate
      {
        engine = cfg.engine;

        hotkey = {
          enabled = cfg.hotkey.enable;
          key = cfg.hotkey.key;
          mode = cfg.hotkey.mode;
        };

        audio.feedback.enabled = true;
        output.shift_enter_newlines = true;
        meeting.enabled = true;
        history.enabled = true;
      }
      (
        recursiveUpdate (optionalAttrs (cfg.model != null) {
          ${cfg.engine} = {
            model = cfg.model;
          };
        }) cfg.extraConfig
      );
in
{
  options.programs.voxtype = {
    enable = mkEnableOption "Voxtype push-to-talk voice-to-text";

    package = mkOption {
      type = package;
      default = defaultPackage;
      defaultText = literalExpression "selected from the host GPU vendor";
      description = ''
        Voxtype package to install.

        Defaults to an ONNX variant for the active engine:
        MIGraphX for AMD, CUDA for NVIDIA, CPU otherwise.
        Whisper selects ROCm for AMD, Vulkan for NVIDIA, CPU otherwise.
      '';
    };

    osd = {
      enable = mkEnableOption "the Voxtype on-screen display" // {
        default = true;
      };

      package = mkOption {
        type = package;
        default = osdPackage;
        defaultText = literalExpression "voxtype.packages.\${system}.osd-gtk4";
        description = "OSD frontend installed beside the daemon.";
      };
    };

    engine = mkOption {
      type = str;
      default = "parakeet";
      description = "Transcription engine.";
    };

    model = mkOption {
      type = nullOr str;
      default = defaultModel;
      defaultText = "parakeet-tdt-0.6b-v3-Q8_0.gguf on Voxtype 2.0+, parakeet-tdt-0.6b-v3 before";
      description = ''
        Model to download and select for the active engine.
        Set to null to let Voxtype use its built-in default.

        For `parakeet` this is `parakeet-tdt-0.6b-v3-Q8_0.gguf` when the pinned
        Voxtype is 2.0 or later and `parakeet-tdt-0.6b-v3` before that, because
        2.0 rejects the 1.x ONNX model names.
      '';
    };

    hotkey = {
      enable = mkOption {
        type = bool;
        default = true;
        description = "Enable built-in evdev hotkey detection.";
      };

      key = mkOption {
        type = str;
        default = "F5";
        description = "evdev key name used for push-to-talk or toggle.";
      };

      mode = mkOption {
        type = enum [
          "push_to_talk"
          "toggle"
        ];
        default = "toggle";
        description = "Hotkey activation mode.";
      };
    };

    autoStart = mkEnableOption "the Voxtype daemon at login" // {
      default = true;
    };

    autoDownloadModel = mkEnableOption "model download via a oneshot systemd user service at login" // {
      default = true;
    };

    slice = mkOption {
      type = str;
      default = "background-graphical";
      description = "Systemd slice for the auto-started daemon.";
    };

    extraConfig = mkOption {
      type = attrsOf anything;
      default = { };
      example = {
        output.notification.on_transcription = false;
        text.spoken_punctuation = true;
      };
      description = ''
        Extra Voxtype settings merged over the module defaults.
        Values are written to ~/.config/voxtype/config.toml as TOML.
      '';
    };
  };

  config = mkIf cfg.enable {
    home.packages = [ cfg.package ] ++ optional cfg.osd.enable cfg.osd.package;

    xdg.configFile."voxtype/config.toml".source = pkgs.writers.writeTOML "voxtype-config.toml" settings;

    user.files.persistence.directories = [
      ".local/share/voxtype"
      ".local/state/voxtype"
    ];

    systemd.user.services.voxtype-model-download = mkIf (cfg.autoDownloadModel && cfg.model != null) {
      Unit = {
        Description = "Download the Voxtype model";
        Before = optional cfg.autoStart "autoRun--voxtype.service";
      };

      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "-${getExe cfg.package} setup --download --model ${escapeShellArg cfg.model} --quiet --no-post-install";
      };

      Install.WantedBy = [ "default.target" ];
    };

    user.autorun.services.voxtype = mkIf cfg.autoStart {
      package = cfg.package;
      extraArgs = [ "daemon" ];
      inherit (cfg) slice;
    };
  };
}
