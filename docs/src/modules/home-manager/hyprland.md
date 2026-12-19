# Hyprland Helpers - Typed Nix API for the Home-Manager Hyprland Module

## Purpose

The `core.hyprland` modules extend the upstream Home-Manager `wayland.windowManager.hyprland` module with a typed Nix
API for window rules, permissions, slide-in popups, input defaults, and Lua config generation.
They target the HM-native Lua configuration format set by `configType = "lua"`, which is the repository default.

## Entry Point

- **Main file**: [`modules/home-manager/core/hyprland/default.nix`](../../../../modules/home-manager/core/hyprland/default.nix)
- **Supporting files**: `input.nix`, `permission.nix`, `slideIn.nix`, `workspaces.nix`, `lua.nix`, `types.nix`,
  `noctalia.nix`, and all files under `lua/*`, in the same directory.

The module structure is:

```text
default.nix           # Top-level importer
├── permission.nix    # custom-settings.permission
├── slideIn.nix       # custom-settings.slideIn
├── input.nix         # settings.config defaults: cursor, binds, input, misc
├── workspaces.nix    # custom-settings.workspaces
├── lua.nix           # custom-settings.lua
│   └── lua/          # Lua source files, with @placeholder@ substitution
│       └── opt/      # Conditionally loaded Lua modules
└── types.nix         # Shared type definitions
```

### Options

{{#include ../../../generated/core-hyprland-options.md}}

## Architecture / Services / Scope

### `input.nix`

Sets sensible default values under `settings.config` for cursor behaviour, input device settings, keyboard binds, and misc Hyprland options.

Default config covers:

- `cursor`: warp behaviour, hardware cursors, inactivity timeout, hide-on-key-press
- `binds`: workspace back-and-forth, allow workspace cycles, focus method
- `input`: keyboard layout, follow-mouse, touchpad, sensitivity, accel profile
- `misc`: DPMS on key/mouse events

### `permission.nix`

Defines `custom-settings.permission` for screen copy and plugin permission grants:

```nix
custom-settings.permission = {
  screenCopy = [ pkgs.firefox pkgs.obs ];
  plugin = [ pkgs.hyprlandPlugins.hypr-dynamic-cursors ];
};
```

### `slideIn.nix`

Add the option `custom-settings.slideIn` to define a list of edge-sliding popup windows.
Each entry configures a keybind, executable, window class, position, and optional window rules.
Uses **Pyprland scratchpads** for dropdown-style window management.

Architecture:

- [**Nix module**](../../../../modules/home-manager/core/hyprland/slideIn.nix): generates `~/.config/pypr/config.toml`,
  registers `systemd.user.services.pyprland`, and allocates it to the UWSM background slice.
  Scratchpad sections are named `slide-N`; the `name` key is not written into the TOML because pyprland rejects unknown options.
- [**Lua module**](../../../../modules/home-manager/core/hyprland/lua/opt/slide_in.lua):
  registers `hl.bind(...)` calls that toggle the scratchpads and reloads the `pyprland` user service on `hyprland.start`.
  It uses `reload-or-restart` so a still-active-but-stale service left behind by a crashed session is reloaded rather
  than restarted, avoiding audio gaps and screen flashes on config reloads.

### `lua.nix`

Defines `custom-settings.lua`, the Lua config generation subsystem:

- **`enable`**, a boolean: enables pure Lua configuration files with Nix substitution support.
- **`variables`**, an attrset of `nullOr str`: key-value pairs for `@placeholder@` substitution in Lua source files.
  Each key `foo` replaces `@foo@` only in Lua modules that reference that placeholder.
  Modules that don't reference a given placeholder are unaffected, so bundled modules can use disjoint placeholder sets.
  A placeholder referenced by a module but absent from `variables` is an error.
  Some variables are pre-populated automatically, as described under `applicationBinds` below.
  Common injected values include paths to `playerctl`, `wpctl`, `zenity`, `hyprshutdown`, and `uwsm-app`.
- **`luaModules`**, a list of paths: Lua source files to copy into the Hyprland config directory and `require` from `init.lua`.
  Each file undergoes `@placeholder@` substitution using the `variables` attrset.
  Defaults to the bundled `lua/binds.lua`.
  This is also where repo-local layouts can register themselves via `hl.layout.register(...)` before selecting them
  with values like `general.layout = "lua:split-tree"`.
- **`luaExtras`**, a list of paths: extra Lua files or directories copied into the Hyprland config directory without auto-loading them.
  Useful for helper libraries and multi-file layouts.
  Repo-local helpers such as `helpers/*` and `layout/split-tree/*` are shipped this way, then loaded with `require(...)` from auto-loaded modules.
- **`applicationBinds`**, an attrset of `str`: application keybinds passed into Lua generation.
  Each attr key is a bind string and each attr value is a command string.
  Rendered into `@applicationBinds@` as Lua table entries consumed by `binds.lua`.
  Generated Lua iterates over those table entries and creates `hl.bind(..., hl.dsp.exec_cmd(...))` calls for each bind/command pair.
- **`validate`**, a boolean (default `true`): validates the generated Hyprland config and all Lua files at build time.
  The module assembles the generated `hypr/*` files in an isolated directory, syntax-checks every `.lua` file with Lua, detaches Lua event subscriptions so verification does not spawn processes, and runs `Hyprland --verify-config`.
  The validation derivation is added to `home.checks`, so it builds as a dependency of the Home Manager generation and fails the build without running during activation.

#### Lua bind pattern

In `lua/binds.lua`, binds use the inline Lua expression pattern via `settings.bind` with `attrsToLuaInlineArgs`.
The generated Lua calls `hl.bind(...)` with first-class dispatcher functions:

```lua
hl.bind("SUPER + Q", hl.dsp.window.kill())
hl.bind("SUPER + SHIFT + SPACE", hl.dsp.window.float({ action = "toggle" }))
hl.bind("ALT + R", hl.dsp.submap("resize"))
hl.define_submap("resize", function()
  hl.bind("ESCAPE", hl.dsp.submap("reset"))
  -- ...
end)
```

This pattern keeps bind and submap definitions inline in Lua.
Submaps are defined via `hl.define_submap(name, fn)` alongside related `hl.bind(...)` calls.

### `workspaces.nix`

Workspace configuration module at `modules/home-manager/core/hyprland/workspaces.nix`.
Handles workspace naming, monitor assignments, and startup applications with startup-only monitor assignment behaviour:

- **Startup-only assignment**: Monitor assignments run once via `hl.on("hyprland.start")` Lua event hook by focusing
  each configured monitor/workspace pair to instantiate those workspaces, then restoring previous focus.
  Users can move workspaces freely after startup without interference.
- **Conditional Lua module**: The `lua/opt/workspaces.lua` module is automatically added to the Lua config only when `custom-settings.workspaces.enable = true`.
  If disabled, no workspace Lua code is loaded.
- **Configuration source**: Workspace data (name, monitor,
  startup commands) is defined in user configs via the typed `custom-settings.workspaces.definitions` option and passed to Lua as `@workspaceConfig@` variable.

Enable and configure workspaces in user home config:

```nix
wayland.windowManager.hyprland.custom-settings.workspaces = {
  enable = true;
  definitions = {
    "1" = {
      name = "Terminal";
      monitor = "DP-6";  # startup-only; workspace can be moved after launch
      startup = [ (lib.getExe pkgs.alacritty) ];  # runs when workspace first created
    };
    "2" = {
      name = "Browser";
      monitor = "DP-1";
      startup = [ (lib.getExe config.programs.firefox.package) ];
    };
    # ...
  };
};
```

The module generates:

- Lua substitution variable `@workspaceConfig@` with workspace definitions as JSON
- Conditionally loads `lua/opt/workspaces.lua` to register startup hooks and workspace rules

### `lua/opt/workspaces.lua`

Lua module at `modules/home-manager/core/hyprland/lua/opt/workspaces.lua` that registers workspace configuration.
It is **only** loaded when `custom-settings.workspaces.enable = true`.
Receives workspace data via `@workspaceConfig@` placeholder substitution and:

- Registers `hl.on("hyprland.start")` hook to create/focus configured workspaces on their target monitors once at startup, then restores previous focus
- Calls `hl.workspace_rule()` for each workspace to set persistent names, startup commands, and forwarded `extraRules`

| Placeholder | Source | Description |
| ------------------- | ---------------------------------------- | ------------------------------ |
| `@workspaceConfig@` | `custom-settings.workspaces.definitions` | Workspace config table as JSON |

### `lua/binds.lua`

The default Lua bind template at `modules/home-manager/core/hyprland/lua/binds.lua`.
Uses `@placeholder@` substitution for dynamic injection.
Substitution is per-file; only placeholders actually present in this template are replaced; other Lua modules are unaffected by binds.lua's placeholder set.

| Placeholder | Source | Description |
| ------------------------ | -------------------------------------- | ---------------------------------------- |
| `@applicationBinds@` | `custom-settings.lua.applicationBinds` | Auto-generated Lua table of app keybinds |
| `@playerctl@` | Auto-injected | Path to `playerctl` binary |
| `@wpctl@` | Auto-injected | Path to `wpctl` binary |
| `@zenity@` | Auto-injected | Path to `zenity` binary |
| `@hyprshutdown@` | Auto-injected | Path to `hyprshutdown` binary |
| `@uwsmApp@` | Auto-injected | Path to `uwsm-app` helper |
| `@DEFAULT_AUDIO_SINK@` | `custom-settings.lua.variables` | Audio sink name |
| `@DEFAULT_AUDIO_SOURCE@` | `custom-settings.lua.variables` | Audio source name |

Add custom placeholders by extending `custom-settings.lua.variables`.

Mouse gesture binds use a press handler that returns `request_release`,
which re-runs the same callback on release so the end handler can run.
Hyprland rejects `release`, `click` and `drag` on `mouse` binds.

### `noctalia.nix`

Integrates the [Noctalia](https://github.com/noctaliawm/noctalia) desktop shell as a Hyprland companion.
Requires the `noctalia` flake input.

The module:

- Enables `programs.noctalia` and `systemd`, pins `package` from the `noctalia` flake input's packages, and applies Hyprland support for Noctalia windows.
- Mirrors a full exported Noctalia config as a typed Nix attrset named `noctaliaSettings`,
  covering bar layouts with monitor overrides, shell panel/screen corners/screenshot/session actions, theme, wallpaper,
  calendar, control-center shortcuts, desktop/lockscreen widgets, notification layer, plugin settings, widget config, brightness, and more.
- Does **not** declare top-level `colors` or `plugins` HM options, and does **not** manage raw JSON files directly.
- Persists `~/.local/share/noctalia` via `user.files.persistence.directories`.
- Reads `core.profile.avatar.path` -> `shell.avatar_path` and `core.profile.wallpaper.directory` -> `wallpaper.directory`.
  Wallpaper fill mode is hardcoded and is not a profile option.
- Location is driven by `core.profile.location.secret`, a SOPS secret name.
  Two modes:
  - **Normal**, where `secret == null`: sets `programs.noctalia.settings`.
    No location block.
  - **Secret**, where `secret != null`: base TOML generated at build time;
    activation copies it to `~/.config/noctalia/config.toml` and appends `[location] address` from the decrypted SOPS secret.

The user-side Hyprland config pairs with this module via Noctalia IPC keybinds for fullscreen, special workspace toggles, settings, and audio/brightness dispatchers.
Workspace rules in the user config set `persistent = true` for defined workspaces so they are always available regardless of Noctalia lifecycle.

### `types.nix`

Shared type definitions used across the modules:

- `monitorSelector` - typed Nix attrs for monitor matching by `name` or `index`
- `workspaceSelector` - typed Nix attrs for workspace matching by `id`, `relativeId`, `name` or `special`
- `rule` - all typed window rule properties, including float, fullscreen, opacity, size, move, `center`, monitor and workspace, plus dozens more
- `windowMatch` - match condition types: `class`, `title`, `initialClass`, `initialTitle`, `tag`, `xwayland`, `float`, `fullscreen`, `pin`, `focus`, `group`, `modal`, `fullscreenstate`, `workspace`, `content`, `xdg_tag`
  - Match patterns are RE2 regexes: lookahead and lookbehind are unsupported.
    Prefix a pattern with `negative:` to invert the match.

### Usage Example

```nix
{
  wayland.windowManager.hyprland = {
    enable = true;
    configType = "lua";

    custom-settings = {
      permission = {
        screenCopy = [ pkgs.firefox ];
      };

      lua = {
        enable = true;
        luaModules = [ ./lua/window_rules.lua ];
        applicationBinds = {
          "SUPER + Return" = "${pkgs.kitty}/bin/kitty";
          "SUPER + E" = "${pkgs.nautilus}/bin/nautilus";
        };
      };
    };
  };
}
```

## Operational Notes / Assumptions

- The shared Hyprland module registers the `refresh-xdg-desktop-portal-gtk` Home Manager activation hook.
  It fingerprints `gtk-3.0/gtk.css` and `gtk-3.0/settings.ini` on each activation and restarts an active
  `xdg-desktop-portal-gtk.service` only when that fingerprint changes, because the portal reads its GTK3 configuration at process startup.
- All options live under `custom-settings` to avoid collision with upstream HM Hyprland options.
- `lua.nix` auto-injects `applicationBinds`, `playerctl`, `wpctl`, `zenity`, `hyprshutdown`,
  and `uwsmApp` as substitution variables, so there is no need to set those manually.
- Variable substitution is per-file: each Lua module only receives replacements for `@placeholder@` tokens it actually contains.
  A variable defined but unused by a given module is silently ignored for that module.
  A placeholder referenced by a module but missing from `variables` is an error.
- Syntax errors and invalid Hyprland config keys fail the build through the `validate` derivation; runtime-only Lua errors can still occur after startup.
- Eager `hl.timer(...)` calls at Lua load time crash `Hyprland --verify-config`; create timers lazily.
- Electron windows are tagged with `electron` and receive `no_auto_hdr = true` so fullscreen Electron apps do not trigger the auto HDR path on HDR-capable monitors.
- CamelCase naming in Nix is translated to snake_case in the Lua output.
