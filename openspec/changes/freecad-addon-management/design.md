# Design: Declarative FreeCAD addon and macro provisioning

## Context

FreeCAD 1.1.4 stores user data under `~/.local/share/FreeCAD/v1-1/`, not the unversioned `~/.local/share/FreeCAD/` directory. The files that matter here are:

- `v1-1/Mod/<addon>` — workbenches and extensions.
- `v1-1/Macro/<name>` — macros and their importable Python modules.
- `v1-1/freecad_mcp_settings.json` — FreeCAD MCP addon settings.

The current machine has hand-managed addons (`Fasteners`, `FreeCADMCP`, and others) and hand-managed macros. `FreeCADMCP` was copied manually. Its settings currently enable remote access and auto-start, allow LAN and Tailscale ranges, and store the auth token in plaintext. The auth token is not in sops.

Version and dependency check against the locked input (`nixpkgs` rev `2786a2a`):

- `pkgs.freecad` resolves to `1.1.4`, so the `v1-1` data directory is correct.
- `python312Packages.mcp` resolves to `2.3.0`.
- `certifi`, `pyjwt`, `anyio`, `validators`, and `pydantic` all satisfy the `v0.1.33` floors.

No nixpkgs bump or vendored Python dependency set is needed for this change.

The repository already has the pieces this change should reuse:

- `purpose.diy.cad` owns the CAD package set.
- `modules/nixos/hm-helper/` opens ports based on Home-Manager user options.
- `pkgs/lidarr-plugins` and similar packages wrap upstream plugin trees.
- `sops.templates` is already used for runtime configuration files containing secrets.
- `modules/home-manager/user/autorun.nix` shows the `attrsOf (submodule ...)` pattern used for extensible entries.

Constraints from the request:

- Hybrid design: curated known addons plus an escape hatch for arbitrary entries.
- Additive only: provision declared addons and macros; do not take ownership of the whole `Mod` or `Macro` directories.
- Runtime management must keep working for everything that is not declared.
- FreeCAD MCP must be reachable from other machines.

## Goals / Non-Goals

### Goals

- Add `purpose.diy.cad.freecad` with typed options for addons, macros, and MCP.
- Provision `Fasteners` and `FreeCADMCP` through Nix.
- Provision `ThreadCut` and `VentFeature` as paired macro units, including their `.py` modules.
- Keep addon and macro source pins in Nix so a rebuild is reproducible.
- Leave undeclared addons and macros untouched and usable through the Addon Manager.
- Configure FreeCAD MCP with a sops-backed token, explicit IPv4 allowlist, auto-start, and remote listening.
- Open TCP `9875` through the existing Home-Manager helper pattern.
- Document the module, security model, and migration.

### Non-Goals

- Replacing or disabling the FreeCAD Addon Manager.
- Managing every currently installed addon.
- Auto-wiring every MCP client. The module provides a safe server wrapper; client configuration stays with the client module.
- Running FreeCAD as a headless system service.
- Adding TLS to the RPC listener. The upstream addon speaks plaintext; use trusted networks or an SSH tunnel when that matters.
- Solving package updates for arbitrary addons. Curated addons are bumped in `pkgs/`; arbitrary entries are pinned by the user.

## Approaches Considered

### Thin registry only

A single Home-Manager registry that accepts a source path for every addon and macro, with no curated packages and no NixOS helper.

Rejected because it leaves MCP token handling and firewall setup as copy-pasted user config, and every addon entry needs its own hash inline.

### Curated packages only

Named packages under `pkgs/freecad-addons`, with a fixed list of enabled addons and no generic entries.

Rejected because it is not extendable without editing `pkgs/`, which contradicts the request for an extendable module.

### Hybrid registry with typed MCP (selected)

Curated packages for known addons, a generic `source`/`subdir` escape hatch, a generic macro file registry, and a dedicated typed MCP submodule.

Selected because it keeps common addons one-line, keeps arbitrary addons possible, and gives MCP the security-specific handling it needs.

## Decisions

### Decision 1: Module location and namespace

Add `modules/home-manager/purpose/diy/freecad/default.nix` and import it from `modules/home-manager/purpose/diy/default.nix`.

Options live under:

```nix
purpose.diy.cad.freecad = {
  enable = true;
  addons = { ... };
  macros = { ... };
  mcp = { ... };
};
```

`enable` defaults to `config.purpose.diy.cad.enable`. The module still requires `purpose.diy.cad.enable` so the package set and persistence rules stay in one place.

The module is Home-Manager only. Firewall access is a NixOS concern and lives in the helper module.

### Decision 2: Resolve FreeCAD's versioned data directory

Do not hardcode `v1-1` in the user-facing options. Derive the default from the packaged FreeCAD version:

```nix
freecadMajorMinor = "${lib.versions.major pkgs.freecad.version}-${lib.versions.minor pkgs.freecad.version}";
dataDir = "${config.home.homeDirectory}/.local/share/FreeCAD/v${freecadMajorMinor}";
```

Expose `dataDir` as an override for unusual packaging. This keeps addons and macros in the directory FreeCAD actually reads when the package is updated.

FreeCAD 1.1 selects `v1-1` when that directory exists, and falls back to the unversioned base or the most recent versioned directory otherwise. The module creates `v1-1` during activation, so FreeCAD selects it. On a machine that still has only the unversioned tree, undeclared addons and macros in that tree will no longer be visible after the versioned directory appears; migration must move anything still needed into `v1-1` first. The current desktop already has a populated `v1-1` tree.

### Decision 3: Addon registry

`addons` is `attrsOf (submodule ...)`. Each entry supports:

```nix
addons.fasteners = { };

addons.private-thing = {
  source = pkgs.fetchFromGitHub { ... };
  subdir = "workbench";
  target = "PrivateThing";
  mode = "link";
};
```

`freecad-mcp` is deliberately not set through this option. `mcp.enable` owns the addon entry so the addon, server wrapper, and settings cannot be provisioned twice. Setting `addons.freecad-mcp` explicitly is a clear evaluation error.

Submodule options:

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `enable` | `bool` | `true` | Entry is provisioned unless explicitly disabled. |
| `package` | `nullOr package` | curated default for known names | Prebuilt addon package. |
| `source` | `nullOr path` | `null` | Raw upstream source tree. |
| `subdir` | `str` | `"."` (or curated value) | Directory inside `source` that becomes the addon root. |
| `target` | `str` | entry name | Directory name when copied into the Nix module path. |
| `mode` | `enum [ "link" "copy" "seed" ]` | `"link"` | How the addon is exposed to FreeCAD. |

Resolution:

- Known names default to their curated package. `fasteners` resolves to `pkgs.freecad-fasteners`. `freecad-mcp` is resolved internally for `mcp.enable`, but users do not set it through this option.
- If `source` is set, it wins over the curated package.
- If neither is available, evaluation fails with a clear assertion.
- `target` defaults to the curated target when the package declares one, otherwise the attribute name.

Modes:

- `link`: pass the package's addon root through `--module-path`. Read-only, Nix-owned. Default.
- `copy`: copy the tree into `nixModDir/<target>` on activation and pass `nixModDir`. Writable between activations, refreshed on rebuild.
- `seed`: copy only when `nixModDir/<target>` does not exist, then leave it alone. The entry is provisioned once and the user owns it afterwards.

`link` is the default because it matches the rest of the repository and makes the pin obvious. `seed` is the escape hatch for addons that must remain runtime-mutable after first install.

`nixModDir` defaults to `${config.xdg.dataHome}/freecad/nix-mod`.

#### Addon Manager isolation

Declared addons are not placed in `dataDir/Mod`. FreeCAD's Addon Manager only scans its standard module directory (`fci.DataPaths().mod_dir`) and its installation manifest, so addons passed through `--module-path` are invisible to it. This is the supported way to keep Nix-owned addons out of Addon Manager updates without disabling them.

FreeCAD 1.1.4 supports this through `--module-path` (`AdditionalModulePaths`). `FreeCADInit.py` loads every entry in `AdditionalModulePaths` into its module registry. The Addon Manager's `AddonCatalogEntry.is_installed`, `InstallationManifest`, and update checker all use only `DataPaths().mod_dir`.

Do not use `ADDON_DISABLED` or `--disable-addon` for this. Both stop FreeCAD from loading the addon; neither stops Addon Manager from managing it.

Only declared targets are touched. The module must not delete, mark disabled, or rewrite undeclared entries in `Mod`.

### Decision 4: Macro registry

`macros` is `attrsOf (submodule ...)` with an explicit file map, because paired macros are common:

```nix
macros.threadcut.files = {
  "ThreadCut.FCMacro" = "${self}/modules/home-manager/purpose/diy/freecad/macros/ThreadCut.FCMacro";
  "ThreadCut.py" = "${self}/modules/home-manager/purpose/diy/freecad/macros/ThreadCut.py";
};

macros.ventfeature.files = {
  "VentFeature.FCMacro" = "${self}/modules/home-manager/purpose/diy/freecad/macros/VentFeature.FCMacro";
  "VentFeature.py" = "${self}/modules/home-manager/purpose/diy/freecad/macros/VentFeature.py";
};
```

Each entry supports:

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `enable` | `bool` | `true` | Entry is provisioned unless explicitly disabled. |
| `files` | `attrsOf path` | required | Target filename under `Macro/` to source file. |
| `mode` | `enum [ "link" "copy" "seed" ]` | `"link"` | How the files are placed. |

The file map keeps the `.FCMacro` launcher and its importable `.py` module in the same unit. Target names preserve the exact filename FreeCAD and the macro's import logic expect.

Macro source files live in `modules/home-manager/purpose/diy/freecad/macros/` in this repository. That directory is the source of truth for the two declared macros. Undeclared macros stay untouched in the user macro directory.

### Decision 5: Addon packages

Add `pkgs/freecad-addons/` with:

- `default.nix` exporting the package set.
- `mkFreeCadAddon.nix` helper for upstream workbench trees.
- `fasteners.nix` pinned to the upstream repository.
- `freecad-mcp.nix` pinned to the upstream MCP repository.

`pkgs/default.nix` exposes the individual derivations as `freecad-fasteners` and `freecad-mcp`, so flake package outputs remain derivations.

The module resolves curated addons from those names.

Initial pin: `shaise/FreeCAD_FastenersWB` at `V0.6.00-beta` (commit `375a73d9706a30072c132fb061e7636e8ed99f82`), matching the installed `package.xml` version `0.6.00`. Bumping to `V0.6.03-beta` is a separate update.

The package installs the workbench tree under:

```text
$out/share/freecad/Mod/Fasteners
```

and exposes that path through `passthru.freecadAddon`. The registry uses `passthru.freecadAddon` when present, so package layout stays a package concern.

The installed tree is read-only under `mode = "link"`. Fasteners does not need to write into its own directory. If a future addon does, that entry uses `mode = "copy"` or `mode = "seed"`.

### Decision 6: FreeCAD MCP package and wrapper

Add `pkgs/freecad-addons/freecad-mcp.nix`, exposed as `pkgs.freecad-mcp`, built from `neka-nat/freecad-mcp` tag `v0.1.33` (commit `72ec8af8c2dd44455532c2aed643e93ff9cb7512`).

The package provides both halves from one source:

- `bin/freecad-mcp` — the external MCP server.
- `share/freecad/Mod/FreeCADMCP` — the addon tree.
- `passthru.freecadAddon` — the addon path used by the registry.

Build with Python 3.12 and nixpkgs' existing dependencies:

```nix
dependencies = [
  anyio
  certifi
  mcp
  pyjwt
  pydantic
  validators
] ++ mcp.optional-dependencies.cli;
```

The MCP addon and server are version-locked by construction because they come from the same derivation.

Add a wrapper named `freecad-mcp` that reads the token from the sops secret at runtime:

```sh
export FREECAD_MCP_TOKEN="$(cat "${config.sops.secrets.<name>.path}")"
exec "${pkgs.freecad-mcp}/bin/freecad-mcp" "$@"
```

The wrapper prevents the token from appearing in MCP client JSON or argv. It is installed only when `freecad.mcp.enable` is true. The unwrapped package remains available for debugging.

This is a correctness requirement, not a preference: the packaged server and addon share one source pin, so the MCP server's protocol version matches the addon it talks to.

### Decision 7: MCP settings as a sops template

`freecad_mcp_settings.json` is written through `sops.templates`, not `home.file`, because it contains the auth token:

```nix
sops.templates."freecad-mcp-settings" = {
  path = "${dataDir}/freecad_mcp_settings.json";
  mode = "0600";
  content = builtins.toJSON {
    remote_enabled = mcp.remote.enable;
    allowed_ips = lib.concatStringsSep ", " mcp.remote.allowedIPs;
    auto_start_rpc = mcp.autoStart;
    auth_token = config.sops.placeholder.${mcp.authTokenSecret};
    restricted_mode = mcp.restrictedMode;
    project_roots = mcp.projectRoots;
  };
};
```

The addon rewrites this file when the toolbar settings change. That is allowed between activations; the next Home-Manager activation restores the declared values. This is the intended contract: declared settings win on rebuild, runtime edits are temporary.

The token is conditional. When `authTokenSecret` is `null`, the template writes `auth_token = ""`, which is upstream's "authentication disabled" value. That is only valid for loopback.

The allowlist is IPv4 only. The upstream listener rejects IPv6 entries, so the module asserts every `allowedIPs` entry parses as IPv4 or IPv4 CIDR.

Security requirement:

> Remote MCP exposes `execute_code`, which runs arbitrary Python inside FreeCAD with the user's permissions. When `remote.enable` is true, `authTokenSecret` must be set and the secret must exist in sops. The module must fail evaluation otherwise.

### Decision 8: MCP options

Defaults keep the safe case safe; the desktop host opts into remote access.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `enable` | `bool` | `false` | Install addon, server wrapper, and settings. |
| `port` | `port` | `9875` | Read-only. Upstream hardcodes the listener port. |
| `autoStart` | `bool` | `true` | Start the RPC server when FreeCAD loads. |
| `restrictedMode` | `bool` | `false` | Upstream trusted mode; keeps Python execution. |
| `projectRoots` | `listOf str` | `[]` | Passed through to the addon. |
| `remote.enable` | `bool` | `false` | Bind `0.0.0.0` instead of loopback. |
| `remote.allowedIPs` | `listOf str` | `[ "127.0.0.1" ]` | App-level IPv4 allowlist. |
| `remote.openFirewall` | `bool` | `true` | Open `port` through the NixOS helper when remote access is enabled. |
| `authTokenSecret` | `nullOr str` | `null` | sops secret name for `FREECAD_MCP_TOKEN`. |

Host config for `nixmi` will enable MCP, enable remote access, keep the LAN and Tailscale IPv4 CIDRs from the current settings, and point at the sops secret.

`port` is read-only and fixed at `9875` because upstream hardcodes it in `start_rpc_server(port=9875)` and in the external server's connection target. The settings JSON has no port key, so a configurable option would open a firewall port nothing listens on. If upstream gains a port setting, the option can become writable.

### Decision 9: Firewall helper

Add `modules/nixos/hm-helper/freecad.nix`, following the existing `kde-connect.nix` pattern.

The helper needs more than a boolean because the port is configurable. Extend `modules/nixos/hm-helper/default.nix` to expose the Home-Manager user attribute set, or a small `collectFromUsers` helper, to the imported modules. Then:

```nix
networking.firewall.allowedTCPPorts = lib.unique (
  lib.concatMap (
    user:
    lib.optional
      (user.purpose.diy.cad.freecad.mcp.enable
        && user.purpose.diy.cad.freecad.mcp.remote.enable
        && user.purpose.diy.cad.freecad.mcp.remote.openFirewall)
      user.purpose.diy.cad.freecad.mcp.port
  ) hmUserAttrs
);
```

The helper only opens the port. Network reachability is still bounded by the app-level allowlist, and `networking.firewall` still decides which interfaces can reach it. The existing Tailscale trusted interface continues to work.

### Decision 10: Additive activation and migration

Declared addons and macros are provisioned without taking over the standard `Mod` directory.

- `link` addons are passed to FreeCAD through `--module-path`; nothing is written into `Mod`.
- `copy` and `seed` addons are written into `nixModDir`, which is also passed through `--module-path`.
- Macros are placed with `xdg.dataFile` / `home.file` in the standard macro directory. The Addon Manager only manages macros it knows from its catalog, so unknown local macro files are not update-managed.
- Only declared target paths are touched.

The FreeCAD launcher must always receive the module paths. The module uses `pkgs.freecad.customize` to wrap both CLI and desktop launches with the same `--module-path` flags. A bare `freecad` from `nix-shell` without the wrapper will not see the declared addons.

Migration on `nixmi`:

1. Remove the legacy `v1-1/Mod/Fasteners` symlink and the lowercase `v1-1/Mod/fasteners` tree once, before enabling `addons.fasteners`. Leaving them creates duplicate module names.
2. Remove the hand-copied `v1-1/Mod/FreeCADMCP` tree once, before enabling `addons.freecad-mcp`.
3. Keep the existing `freecad_mcp_settings.json` as a backup, then let the sops template replace it.
4. Put the existing token value into the sops secret so current MCP clients keep working without a client-config change. Rotating the token is a separate operation.
5. Move `ThreadCut.FCMacro`, `ThreadCut.py`, `VentFeature.FCMacro`, and `VentFeature.py` into `modules/home-manager/purpose/diy/freecad/macros/`, then remove the originals from the user macro directory.

The module does not automatically delete the lowercase `fasteners` path or the old MCP tree because they are not in the Nix module path. That cleanup stays explicit.

Undeclared addons in `v1-1/Mod` remain fully under Addon Manager and user control.

### Decision 11: Documentation and tests

Documentation:

- Add a FreeCAD section to `docs/src/modules/home-manager/diy.md`, or a dedicated `freecad.md` page if the section grows too large.
- Include generated options with `{{#include ../../../generated/purpose-diy-freecad-options.md}}`.
- Document MCP security: token required for remote, IPv4 allowlist, plaintext transport, `execute_code` implications.
- Document the runtime-management contract, module-path isolation from Addon Manager, and the one-time migration.

Tests:

- Evaluate the module options and assert the MCP remote-without-token failure.
- Build the affected Home-Manager configuration for `racci`.
- Verify the generated addon/macro targets point at the expected store paths.
- Build the NixOS host to confirm firewall port inclusion.
- Run `nix fmt .`.

## Risks / Trade-offs

- Store symlinks make declared addons read-only. This is intentional; `mode = "copy"` and `mode = "seed"` are available when runtime mutation is required.
- The addon rewrites its settings file. Declared values are restored on activation, so runtime changes do not persist across rebuilds.
- The MCP listener is plaintext. The token prevents unauthenticated use but does not protect data in transit. The design relies on LAN/Tailscale trust and documents the SSH-tunnel alternative.
- Opening `9875` in the firewall is broader than the app-level allowlist. The allowlist is still the final gate, and the host can keep the firewall closed if only Tailscale access is wanted.
- Fasteners is pinned to a beta tag. The pin matches the installed version; updates are explicit.
- The RPC port is not configurable. This matches upstream behaviour and avoids a misleading firewall surface.

## What Is Left

- Remove the old hand-managed `Fasteners`, `fasteners`, and `FreeCADMCP` directories from `~/.local/share/FreeCAD/v1-1/Mod/` once, before the next FreeCAD launch.
- Rotate the MCP token separately if desired; current clients keep working with the preserved token.
