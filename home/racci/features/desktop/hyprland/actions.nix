{
  config,
  osConfig ? null,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib) escapeShellArg getExe;

  onepasswordGui =
    if osConfig != null && (osConfig.programs._1password-gui.enable or false) then
      osConfig.programs._1password-gui.package
    else
      pkgs._1password-gui;

  ocrRegion = getExe pkgs.ocr-region;
  screenshot = getExe pkgs.screenshot;
  screenshotCommand = "SCREENSHOT_PICTURES_DIR=${escapeShellArg config.xdg.userDirs.pictures} ${screenshot}";

  colourPicker = getExe pkgs.colour-picker;
in
{
  wayland.windowManager.hyprland = {
    custom-settings.permission.screenCopy = [
      pkgs.grim
      pkgs.hyprpicker
      pkgs.slurp
    ];

    custom-settings.lua = {
      luaModules = [ ./lua/actions.lua ];
      variables = {
        inherit ocrRegion;
        inherit colourPicker;
        screenshotArea = "${screenshotCommand} area";
        screenshotOutput = "${screenshotCommand} output";
        quickAccessCmd = "${onepasswordGui}/bin/1password --quick-access";
        wlogoutCmd = "pkill wlogout || ${pkgs.wlogout}/bin/wlogout -p layer-shell";
      };
      applicationBinds = {
        "SUPER+T" = "${pkgs.alacritty}/bin/alacritty";
        "SUPER+F" = getExe config.programs.firefox.finalPackage;
        "SUPER+SHIFT+E" = "${pkgs.nautilus}/bin/nautilus --new-window";
      };
    };
  };
}
