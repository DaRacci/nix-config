# On-Demand Apps - Declared but Lazily Installed GUI Applications

## Purpose

On-demand apps keep rarely used GUI tools out of the system and Home-Manager closure while keeping them declared, discoverable, and launchable from the application menu.
Each app is installed into its own mutable profile on first launch.
The profile is a garbage-collection root outside the system image.

## Entry Point

- **Module**: [`modules/home-manager/on-demand.nix`](../../../../modules/home-manager/on-demand.nix)
- **Package**: [`pkgs/on-demand`](../../../../pkgs/on-demand)

## Architecture / Services / Scope

### Options

{{#include ../../../generated/on-demand-options.md}}

### Declaring an app

```nix
apps.onDemand.apps = [
  pkgs.d-spy
  {
    package = pkgs.bustle;
    displayName = "Bustle";
    comment = "Graphical D-Bus message analyser and profiler.";
    categories = [ "Development" "Debugger" ];
  }
];
```

Each entry is either a package or an attribute set with a required `package` option plus overrides.
The package is evaluated, so an upstream rename or removal fails evaluation.
Only package metadata and generated strings are stored in `apps.json`; the package output is not added to the system closure.

`name` defaults to `pname` and must be unique across entries.
`attr` is auto-detected from `name`, `pname`, and `meta.mainProgram`, including lowercase variants, then verified to resolve to the declared package.
Set `attr` explicitly only when auto-detection fails, for example when a package is reached through an alias.

### Desktop entry discovery

The module derives desktop file candidates at evaluation time, in priority order:

1. An explicit `desktopFile` option.
1. The names of `desktopItems` entries, when the package exposes them.
1. The name of a singular `desktopItem`, when present.
1. `<pname>.desktop` and `<binary>.desktop`, derived from `pname` and `meta.mainProgram`.

At runtime the runner tries each candidate against the installed profile, then falls back to scoring every desktop entry by `Exec`, `TryExec`, icon, filename, and display name against the package metadata.
This handles packages whose entry name differs from both `pname` and the binary, such as `org.gnome.dspy.desktop` for `d-spy`.
`meta.description` supplies the stub `Comment`.

### Launch flow

1. Activation writes a stub desktop entry using the declared metadata.
1. Clicking the entry runs `on-demand run <name>`.
1. The runner checks whether the per-app profile still matches the locked nixpkgs revision.
1. If needed, it installs the app into `~/.local/state/on-demand/profiles/<name>/profile` using `nixpkgs#<attr>`.
   NixOS pins the system flake registry to the exact nixpkgs source used to build the system, which is already in the closure, so no separate fetch is needed.
1. It copies the app's actual desktop file and icon into the user data directories.
1. Every `Exec` line, including desktop actions, is rewritten to the runner.
1. The app is executed with the original arguments.

### Cleanup and invalidation

- Each launch updates `~/.local/state/on-demand/last-used/<name>`.
- A daily user timer removes profiles unused for `retentionDays`.
- Removing a profile also wipes its old generations so the next system garbage collection can reclaim the store paths.
- On a nixpkgs revision change, activation removes every on-demand profile and resets stub entries.
  The next launch installs from the current input through the pinned `nixpkgs` registry entry.

### State layout

```text
~/.local/state/on-demand/
  apps.json
  rev
  last-used/
  locks/
  logs/
  profiles/
```

`apps.json` is generated from the module options and is the only data consumed by the runner.

## Operational Notes / Assumptions

- The app must be a standalone GUI application that can be launched from its `bin` output.
  System-integrated software such as services, portals, udev rules, or kernel modules are not suitable for this module.
- The first launch requires Nix evaluation, network access, and a build or cache fetch.
- Zenity provides the pinned progress window.
  The Hyprland rule matches the `zenity` class and the `On-Demand Install:` title prefix.
- The actual desktop file and icon appear only after the first successful install.
  Before that, the menu shows the declared stub.
- The runner tries the evaluation-time candidates first, then infers the desktop entry by scoring.
  `desktopFile` is only an override for packages whose candidates and scoring pick the wrong entry.
