# Continuous Integration

Pipelines live in `.woodpecker/` and run on the self-hosted Woodpecker instance.
The Nix steps run in the `registry.racci.dev/lix-woodpecker:latest` image, which enables the `pipe-operators` experimental feature.

## Codeberg Authentication

Codeberg sometimes blocks unauthenticated API and git HTTP requests during heavy API load, so Nix flake commands that fetch Codeberg inputs need a token.
Add a `CODEBERG_TOKEN` secret to Woodpecker and GitHub with `public read:repository` access.
Woodpecker steps run `nix run .#setup-git` before Nix commands which configures git to use this authentication token.
GitHub Actions steps running Nix set `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_0` and `GIT_CONFIG_VALUE_0` from `secrets.CODEBERG_TOKEN`.

## Check Pipeline

`check.yaml` runs on every push and pull request that targets `master`.
It has three steps:

1. `Evaluate home configurations` evaluates `.#homeConfigurations` and the `activationPackage.drvPath` of every attribute.
1. `Build flake checks` builds `checks.<system>` through `nix-fast-build`.
1. `Run flake checks` runs `nix flake check`.

## Other Pipelines

- `docs-lint.yaml` lints documentation when a documentation path changes.
- `check-upstream-todos.yaml` checks comments that link to upstream pull requests or issues.
- `flake-checker.yaml` validates the flake inputs and outputs.
- `security.yaml` scans pushed commits for secrets.
- `update.yaml` updates the flake locks and opens a pull request.
- `lix.yaml` builds and publishes the CI image when its inputs change.

Pipelines with Nix steps run `nix run .#setup-git` first so flake fetches use `CODEBERG_TOKEN`.
