# Tasks: Declarative FreeCAD addon and macro provisioning

## 1. Addon packages

- [x] Add `pkgs/freecad-addons/mkFreeCadAddon.nix`.
- [x] Add `pkgs/freecad-addons/fasteners.nix`.
- [x] Add `pkgs/freecad-addons/freecad-mcp.nix`.
- [x] Add `pkgs/freecad-addons/default.nix`.
- [x] Register `freecad-addons` in `pkgs/default.nix`.

## 2. Home-Manager module

- [x] Add `modules/home-manager/purpose/diy/freecad/` with addon, macro, and MCP options.
- [x] Resolve curated addon packages and `--module-path` launcher.
- [x] Add copy/seed activation for writable addons.
- [x] Add macro link/copy/seed handling.
- [x] Add MCP settings template, token wrapper, and assertions.
- [x] Import from `modules/home-manager/purpose/diy/default.nix`.
- [x] Make `cad.nix` install the customized FreeCAD package.

## 3. NixOS firewall helper

- [x] Pass Home-Manager user attrs into hm-helper modules.
- [x] Add `modules/nixos/hm-helper/freecad.nix`.
- [x] Register it in `modules/nixos/hm-helper/default.nix`.

## 4. Host wiring and secrets

- [x] Enable Fasteners, macro pairs, and MCP on `nixmi`.
- [x] Add `FREECAD_MCP_TOKEN` to `home/racci/secrets.yaml`, preserving the current token.
- [x] Declare the sops secret through the module.

## 5. Macros

- [x] Add `modules/home-manager/purpose/diy/freecad/macros/ThreadCut.FCMacro` and `ThreadCut.py`.
- [x] Add `modules/home-manager/purpose/diy/freecad/macros/VentFeature.FCMacro` and `VentFeature.py`.

## 6. Docs and verification

- [x] Update `docs/src/modules/home-manager/diy.md` with FreeCAD options and security notes.
- [x] Add the docs prefix override.
- [x] Run `nix fmt .`.
- [x] Build the `racci` Home-Manager activation package.
- [x] Build `nixosConfigurations.nixmi`.
- [x] Build the docs site.
