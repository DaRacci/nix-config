"""Resolve doc pages to repository source paths."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any

OVERRIDES: dict[str, list[str]] = {
    "components/server_monitoring.md": ["modules/nixos/server/monitoring"],
    "modules/fragments/overview.md": [
        "modules/fragments/ai/default.nix",
        "modules/fragments/ai/models/default.nix",
        "modules/fragments/ai/providers.nix",
        "modules/fragments/ai/aliases.nix",
    ],
    "modules/nixos/ai/overview.md": ["modules/nixos/ai"],
    "components/service_guardian.md": ["modules/nixos/server/database/guardian.nix"],
    "modules/home-manager/browser.md": ["home/shared/applications/browser.nix"],
    "modules/nixos/core/facter.md": [
        "modules/nixos/core/hardware/facter.nix",
        "modules/nixos/core/hardware/graphics.nix",
    ],
    "modules/flake/allocations.md": [
        "modules/flake/allocations.nix",
        "modules/flake/apply/system.nix",
        "modules/flake/apply/home-manager.nix",
        "flake/nixos/flake-module.nix",
        "flake/default.nix",
        "lib/builders/default.nix",
    ],
    "modules/nixos/overview.md": ["modules/nixos/default.nix"],
}


def normalize_module_index(raw: dict[str, Any]) -> list[dict[str, str]]:
    entries: list[dict[str, str]] = []
    for value in raw.values():
        path = value.get("path", "")
        path = re.sub(r"^/nix/store/[^/]+-source/", "", path)
        entries.append(
            {
                "path": path,
                "outputName": value.get("outputName", ""),
            }
        )
    return entries


def variant_names(name: str) -> list[str]:
    names = [name]
    for candidate in (name.replace("_", "-"), name.replace("-", "_")):
        if candidate not in names:
            names.append(candidate)
    return names


def common_directory(paths: list[str]) -> str:
    dirs = [Path(path).parent for path in paths]
    if not dirs:
        return ""
    common = dirs[0]
    for directory in dirs[1:]:
        while directory != common and common not in directory.parents:
            common = common.parent
    return common.as_posix()


def page_category_hint(page: str) -> str | None:
    if "/home-manager/" in page:
        return "home-manager"
    if "/nixos/" in page:
        return "nixos"
    return None


def options_modules(
    page_text: str, module_index: list[dict[str, str]], page: str
) -> list[str]:
    names = re.findall(r"generated/([^/}]+)-options\.md", page_text)
    if not names:
        return []
    candidates: list[str] = []
    hint = page_category_hint(page)
    for name in names:
        matches = [
            entry["path"] for entry in module_index if entry["outputName"] == name
        ]
        if hint:
            filtered = [path for path in matches if hint in path]
            if filtered:
                matches = filtered
        for path in matches:
            if path not in candidates:
                candidates.append(path)
    return candidates


def suffix_matches(stem: str, source_root: Path, page: str) -> list[str]:
    modules_root = source_root / "modules"
    if not modules_root.is_dir():
        return []
    page_parts = [
        part for part in Path(page).with_suffix("").parts if part != "modules"
    ]
    scored: list[tuple[int, str]] = []
    for path in sorted(modules_root.rglob("*.nix")):
        relative = path.relative_to(source_root).as_posix()
        path_parts = Path(relative).with_suffix("").parts
        matched = False
        for name in variant_names(stem):
            if path.name == f"{name}.nix" or (
                path.name == "default.nix" and path.parent.name == name
            ):
                matched = True
                break
        if not matched:
            continue
        score = 0
        for left, right in zip(reversed(page_parts), reversed(path_parts)):
            if left == right or left.replace("_", "-") == right.replace("_", "-"):
                score += 1
        scored.append((score, relative))
    if not scored:
        return []
    best_score = max(score for score, _ in scored)
    return [path for score, path in scored if score == best_score]


def resolve_page_sources(
    page: str,
    page_text: str,
    docs_src: Path,
    source_root: Path,
    module_index: list[dict[str, str]],
) -> list[str] | None:
    if page in OVERRIDES:
        return OVERRIDES[page]

    relative = Path(page).with_suffix("")
    exact_file = source_root / relative.with_suffix(".nix")
    if exact_file.is_file():
        return [relative.with_suffix(".nix").as_posix()]

    if (
        page.startswith("hosts/")
        and page != "hosts/overview.md"
        and not page.endswith("/overview.md")
    ):
        relative = Path(page).with_suffix("")
        root = source_root / relative
        if root.is_dir():
            return [relative.as_posix()]

    if page.startswith("modules/") and not page.endswith("overview.md"):
        relative = Path(page).with_suffix("")
        parts = list(relative.parts)
        stem = parts[-1]
        parent = source_root.joinpath(*parts[:-1])
        for name in variant_names(stem):
            file_path = parent / f"{name}.nix"
            if file_path.is_file():
                rel = file_path.relative_to(source_root).as_posix()
                return [rel]
            dir_path = parent / name
            if dir_path.is_dir() and any(dir_path.glob("*.nix")):
                return [dir_path.relative_to(source_root).as_posix()]

    if page.startswith("modules/"):
        included = options_modules(page_text, module_index, page)
        if included:
            if len(included) == 1:
                path = included[0]
                if path.endswith("/default.nix"):
                    return [str(Path(path).parent)]
                return [path]
            common = common_directory(included)
            if common.startswith("modules/") and common != "modules":
                return [common]
            return included

    if page.startswith("modules/"):
        stem = Path(page).stem
        matches = suffix_matches(stem, source_root, page)
        if matches:
            if len(matches) == 1:
                path = matches[0]
                if path.endswith("/default.nix"):
                    return [str(Path(path).parent)]
                return [path]
            common = common_directory(matches)
            if common.startswith("modules/") and common != "modules":
                return [common]
            return matches

    return None


def source_files_for_root(
    root_rel: str, source_root: Path, *, recursive: bool = False
) -> list[str]:
    root = source_root / root_rel
    if root.is_file():
        files = [root_rel]
        sibling_dir = root.with_suffix("")
        if sibling_dir.is_dir():
            iterator = (
                sibling_dir.rglob("*.nix") if recursive else sibling_dir.glob("*.nix")
            )
            for path in sorted(iterator):
                files.append(path.relative_to(source_root).as_posix())
        return files
    if not root.is_dir():
        return []
    if recursive:
        return [
            path.relative_to(source_root).as_posix()
            for path in sorted(root.rglob("*.nix"))
        ]
    main = root / "default.nix"
    files: list[str] = []
    if main.is_file():
        files.append(main.relative_to(source_root).as_posix())
    for path in sorted(root.glob("*.nix")):
        if path.name == "default.nix":
            continue
        files.append(path.relative_to(source_root).as_posix())
    for subdir in sorted(path for path in root.iterdir() if path.is_dir()):
        sub_main = subdir / "default.nix"
        if sub_main.is_file():
            files.append(sub_main.relative_to(source_root).as_posix())
    return files
