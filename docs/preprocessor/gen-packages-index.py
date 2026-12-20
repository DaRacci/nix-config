#!/usr/bin/env python3
"""Generate the package index fragment from package metadata JSON."""

from __future__ import annotations

import argparse
import json
import re
from pathlib import Path
from typing import Any

from docgen import Entry, render_link_list, source_url, write_fragment


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-root", type=Path, default=Path("."))
    parser.add_argument("--package-index-json", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    return parser.parse_args()


def find_source(
    source_root: Path, name: str, position: dict[str, Any] | None
) -> tuple[str, int | None] | None:
    """Resolve a package source path from metadata or tree search."""
    if position:
        raw = position if isinstance(position, str) else position.get("path")
        if raw:
            file_part, _, line_part = str(raw).rpartition(":")
            if file_part and line_part.isdigit():
                raw_path, line = file_part, int(line_part)
            else:
                raw_path, line = str(raw), None
            prefix = str(source_root).rstrip("/") + "/"
            raw_path = raw_path.removeprefix(prefix)
            if raw_path.startswith("pkgs/") and (source_root / raw_path).is_file():
                return raw_path, line

    direct = source_root / "pkgs" / name / "default.nix"
    if direct.is_file():
        return direct.relative_to(source_root).as_posix(), None

    pkgs_root = source_root / "pkgs"
    pattern = re.compile(rf"\b{re.escape(name)}\b")
    for path in sorted(pkgs_root.rglob("*.nix")):
        relative = path.relative_to(source_root).as_posix()
        if relative == "pkgs/default.nix":
            continue
        if pattern.search(path.read_text(encoding="utf-8")):
            return relative, None
    return None


def main() -> int:
    args = parse_args()
    metadata = json.loads(args.package_index_json.read_text(encoding="utf-8"))
    entries: list[Entry] = []
    for name in sorted(metadata):
        data = metadata[name] or {}
        resolved = find_source(args.source_root, name, data.get("position"))
        if resolved is None:
            continue
        path, line = resolved
        entries.append(
            Entry(name, source_url(path, line), data.get("description") or None)
        )
    root = "- `pkgs/`: Contains the package definitions, typically organised by package name.\n"
    write_fragment(args.output, root + render_link_list(entries, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
