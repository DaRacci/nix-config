# Proposal: Declarative FreeCAD addon and macro provisioning

## Why

FreeCAD addons and macros are currently installed by hand through the Addon Manager or by copying files into `~/.local/share/FreeCAD/v1-1/`. That works, but the set is not reproducible, the MCP addon and its settings drift, and the auth token sits in a plaintext JSON file with no declared source.

The repository already provisions user applications declaratively through Home-Manager and already has the building blocks for port opening, secrets, and packaged upstream sources. FreeCAD should use the same model for the subset that is deliberately pinned, while leaving everything else under runtime control.

## What Changes

- Add `purpose.diy.cad.freecad`, a Home-Manager module that provisions addons, macros, and the FreeCAD MCP settings.
- Add a hybrid addon registry:
  - curated packages for known addons;
  - an escape hatch for arbitrary `source` / `subdir` entries.
- Add a macro registry that installs one or more files per macro unit, so paired `.FCMacro` and `.py` files stay together.
- Add `pkgs/freecad-mcp`, built from the same pinned upstream tag as the addon, plus a wrapper that reads the auth token from sops.
- Add `pkgs/freecad-addons` with a `mkFreeCadAddon` helper and the Fasteners workbench.
- Add a NixOS `hm-helper` module that opens the RPC port when a Home-Manager user enables remote MCP access.
- Document the module, its security model, and the one-time migration away from hand-managed copies.

## Impact

- Affected code: `modules/home-manager/purpose/diy/`, `modules/nixos/hm-helper/`, `pkgs/`, `docs/src/modules/home-manager/`.
- Affected user: `racci` on desktop hosts.
- Runtime behaviour: declared addons and macros are Nix-owned; undeclared addons and macros remain manageable through FreeCAD.
- Security: remote MCP is enabled with a token and an explicit IPv4 allowlist; the port is opened through the existing firewall helper.
