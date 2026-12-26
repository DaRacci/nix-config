{
  lib,
  ...
}:
let
  inherit (lib) mkForce;
in
{
  purpose.development.editors.zed.enable = true;
  programs.zed-editor.userSettings = {
    theme = mkForce "Tokyo Night";
    ui_font_size = mkForce 24;

    icon_theme = {
      mode = "dark";
      dark = "Catppuccin Latte";
      light = "Catppuccin Mocha";
    };

    language_models."llama.cpp" = {
      api_url = "http://localhost:11434";
    };

    edit_predictions = {
      provider = "open_ai_compatible_api";
      open_ai_compatible_api = {
        api_url = "http://localhost:11434/v1/completions";
        model = "sweep-next-edit";
        prompt_format = "sweep";
        max_output_tokens = 256;
      };
    };

    agent_servers = {
      Hermes = {
        type = "custom";
        command = "ssh";
        args = [
          "-p2222"
          "-T"
          "-o"
          "BatchMode=yes"
          "hermes@nixai"
          "HERMES_HOME=/data/.hermes exec hermes -p coder acp"
        ];
      };
    };
  };
}
