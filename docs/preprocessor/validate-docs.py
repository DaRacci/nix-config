#!/usr/bin/env python3
"""Validate SUMMARY coverage and generated option include coverage."""

from __future__ import annotations

import argparse
import json
import os
import re
from collections import Counter
from pathlib import Path

from page_sources import normalize_module_index


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--src-root", type=Path, default=Path("src"))
    parser.add_argument("--generated-root", type=Path, default=Path("generated"))
    parser.add_argument("--module-index-json", type=Path, required=True)
    return parser.parse_args()


def check_summary(src_root: Path) -> list[str]:
    errors: list[str] = []
    summary_path = src_root / "SUMMARY.md"
    summary_text = summary_path.read_text(encoding="utf-8")
    summary_links = {
        match.strip()
        for match in re.findall(r"\]\(([^)]+\.md)(?:#[^)]*)?\)", summary_text)
    }
    docs_files = {
        path.relative_to(src_root).as_posix()
        for path in src_root.rglob("*.md")
        if path.name != "SUMMARY.md"
    }
    for missing in sorted(docs_files - summary_links):
        errors.append(f"page not listed in SUMMARY.md: {missing}")
    for dangling in sorted(summary_links - docs_files):
        errors.append(f"SUMMARY.md links missing page: {dangling}")
    return errors


def check_option_includes(
    src_root: Path,
    generated_root: Path,
    module_index: list[dict[str, str]],
) -> list[str]:
    errors: list[str] = []
    path_to_output: dict[str, str] = {}
    output_counts: Counter[str] = Counter()
    for entry in module_index:
        path = entry["path"]
        output = entry["outputName"]
        if not output:
            continue
        path_to_output[path] = output
        output_counts[output] += 1
    ambiguous = {name for name, count in output_counts.items() if count > 1}

    for page_path in sorted(src_root.rglob("*.md")):
        page = page_path.relative_to(src_root).as_posix()
        text = page_path.read_text(encoding="utf-8")
        includes = {
            Path(target).name
            for target in re.findall(r"\{\{#include\s+([^}]+)\}\}", text)
        }
        linked_modules: set[str] = set()
        for target in re.findall(r"\]\(([^)#]+\.nix)\)", text):
            normalized = os.path.normpath(
                os.path.join("docs/src", str(Path(page).parent), target)
            ).replace(os.sep, "/")
            if normalized.startswith("modules/"):
                linked_modules.add(normalized)
        for module in sorted(linked_modules):
            output = path_to_output.get(module)
            if not output or output in ambiguous:
                continue
            fragment = generated_root / f"{output}-options.md"
            if (
                not fragment.is_file()
                or not fragment.read_text(encoding="utf-8").strip()
            ):
                continue
            if f"{output}-options.md" not in includes:
                errors.append(
                    f"{page}: links {module} but misses generated {output}-options.md include"
                )
    return errors


def main() -> int:
    args = parse_args()
    module_index = normalize_module_index(
        json.loads(args.module_index_json.read_text(encoding="utf-8"))
    )
    errors = check_summary(args.src_root)
    errors.extend(
        check_option_includes(args.src_root, args.generated_root, module_index)
    )
    if errors:
        for error in errors:
            print(f"- {error}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
