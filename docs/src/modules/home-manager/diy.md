# DIY & Making - 3D Printing and Maker Tooling

## Purpose

The `purpose.diy` Home-Manager modules provide tooling and configuration for hardware tinkering, 3D printing, and related maker activities.

## Entry Point

- **Printing**: [`modules/home-manager/purpose/diy/printing.nix`](../../../../modules/home-manager/purpose/diy/printing.nix)
- **FreeCAD**: [`modules/home-manager/purpose/diy/freecad/default.nix`](../../../../modules/home-manager/purpose/diy/freecad/default.nix)

## Architecture / Services / Scope

### Printing

The printing module installs 3D-printing software and wires up persistent storage so that settings survive reboots on impermanence-based systems.

#### Options

{{#include ../../../generated/purpose-diy-printing-options.md}}

#### Git Sync

The `gitSync` sub-module adds a long-running systemd user service backed by the packaged `orca-slicer-git-sync` helper.
It watches the OrcaSlicer profile directory and automatically creates a git commit every time a profile file is added, changed, or removed.
This gives a full revision history of slicer settings with zero manual effort.

##### Commit Message Convention

Commit messages are generated automatically based on the type of filesystem event and the location of the file within the repository:

| Event | Commit message format |
| -------------------- | ---------------------------------- |
| File added / created | `feat(<type>): added <name>` |
| File modified | `refactor(<type>): updated <name>` |
| File deleted | `chore(<type>): removed <name>` |

Where:

- **`<type>`** is the name of the first directory component under the repo root, such as `filament`, `process` or `machine`.
  Files placed directly at the root level use the fallback type `config`.
- **`<name>`** is the filename stripped of its extension.
  A file named `Prusament_PLA.json` yields the name `Prusament_PLA`.

**Examples:**

```text
feat(filament): added Prusament_PLA
refactor(process): updated Standard_0.2mm_Quality
chore(machine): removed Prusa_MK4S
```

##### How It Works

1. A systemd user service is started at login and kept alive by systemd.
1. The service uses `inotifywait` from `inotify-tools` in one-shot mode inside a loop to detect any filesystem event
   under the repo path except the `.git` directory.
1. After an event is received the watcher sleeps for a short debounce period to absorb rapid bursts of writes, for example
   when OrcaSlicer rewrites multiple files at once.
1. All pending changes are staged and committed **once per batch**.
   The commit message is derived from the first changed path in that batch, using the same profile-aware naming convention documented above.
1. If the watched directory does not yet exist, for example when OrcaSlicer has never been run, the service polls until it appears,
   then initialises the repository and starts watching.

### FreeCAD

The FreeCAD module provisions addons, macros, and the FreeCAD MCP server without taking over the whole `Mod` or `Macro` directories.
It only touches the entries declared in Nix; everything else remains under the FreeCAD Addon Manager or via other means.

#### FreeCAD options

{{#include ../../../generated/purpose-diy-freecad-options.md}}

#### Addon isolation

Declared addons are not placed in the standard `Mod` directory.
Their store paths reach FreeCAD through `--module-path` instead,
which FreeCAD loads as additional module roots.
The Addon Manager only scans the standard `Mod` directory and its installation manifest, so declared addons do not receive update checks, repairs, or uninstall actions from it.

`mode = "link"` passes the Nix store path directly.
`mode = "copy"` copies into `~/.local/share/freecad/nix-mod` on every activation.
`mode = "seed"` copies once and leaves the target runtime-owned.

Undeclared addons in `Mod` stay fully managed by the Addon Manager.

#### Macros

A macro unit maps target filenames to source files.
This keeps a `.FCMacro` launcher and its importable `.py` module together:

```nix
macros.threadcut.files = {
  "ThreadCut.FCMacro" = "${self}/modules/home-manager/purpose/diy/freecad/macros/ThreadCut.FCMacro";
  "ThreadCut.py" = "${self}/modules/home-manager/purpose/diy/freecad/macros/ThreadCut.py";
};
```

The module splits the files by type. `*.py` files from every enabled macro unit, plus any `sharedFiles = [ path … ]` helper modules,
are collected into one generated addon with a `package.xml` whose version defaults to the flake revision.
That addon is linked into FreeCAD's `Mod/` directory as an installed addon,
so the feature proxies are importable when a document restores and shared helpers are simply another module on the same path.
Everything else is linked into the standard `Macro` directory by default and stays the tool the user runs.

The Addon Manager only manages macros from its catalogue, so these local files are not update-managed.

#### FreeCAD MCP

`mcp.enable` provisions the `FreeCADMCP` addon, the `freecad-mcp` server wrapper, and the addon settings file.
Remote access requires `authTokenSecret`; the module fails evaluation without one.
The settings file is rendered through `sops.templates` with mode `0600`, and the wrapper reads the token from the sops secret instead of putting it in a client config or argv.

```nix
mcp = {
  enable = true;
  authTokenSecret = "FREECAD_MCP_TOKEN";

  remote = {
    enable = true;
    allowedIPs = [
      "127.0.0.1"
      "192.168.2.0/24"
      "100.64.0.0/10"
    ];
    openFirewall = true;
  };
};
```

`allowedIPs` accepts IPv4 addresses and CIDR ranges only; the upstream listener ignores IPv6 entries.
The NixOS helper opens `9875` when a Home-Manager user enables remote access and `openFirewall`.

Security:

> The MCP listener is plaintext XML-RPC and exposes `execute_code`, which runs arbitrary Python with the user's permissions.
> Set a token whenever remote access is enabled, keep the allowlist narrow, and use trusted networks or an SSH tunnel on networks you do not control.

MCP clients should launch the wrapped `freecad-mcp` from the Home-Manager profile:

```json
{
  "mcpServers": {
    "freecad": {
      "command": "freecad-mcp"
    }
  }
}
```

#### Runtime management contract

- Declared addons and macros are Nix-owned according to their `mode`.
- Undeclared entries in `Mod` and `Macro` are untouched.
- The Addon Manager keeps working for undeclared addons.
- A bare upstream `freecad` binary does not see the declared module paths; use the Home-Manager-provided `freecad`.

### Usage Example

```nix
{ ... }: {
  purpose.diy.enable = true;

  purpose.diy.printing = {
    enable = true;

    gitSync = {
      enable = true;
      # Optional: use a custom path outside the OrcaSlicer config directory
      # repoPath = "/home/alice/slicer-profiles";
    };
  };

  purpose.diy.cad = {
    enable = true;

    freecad = {
      enable = true;

      addons.fasteners = { };

      mcp = {
        enable = true;
        authTokenSecret = "FREECAD_MCP_TOKEN";

        remote = {
          enable = true;
          allowedIPs = [
            "127.0.0.1"
            "192.168.2.0/24"
          ];
          openFirewall = true;
        };
      };
    };
  };
}
```

## Operational Notes / Assumptions

- The git repository is initialised with `git init` and an initial commit the first time the service starts if no `.git` directory exists.
- The service is set to restart on failure so transient errors do not leave settings un-tracked.
- Because the watcher operates on the live OrcaSlicer profile directory, no separate mirroring or rsync step is needed.
