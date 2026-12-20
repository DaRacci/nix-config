#!/usr/bin/env python3
"""Generate the lib index fragment from lib source files."""

from __future__ import annotations

import argparse
from pathlib import Path

from docgen import Entry, render_link_list, source_url, write_fragment


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-root", type=Path, default=Path("."))
    parser.add_argument("--output", type=Path, required=True)
    return parser.parse_args()


def leading_description(path: Path) -> str | None:
    """Read the first leading comment line of a source file."""
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        if not stripped.startswith("#"):
            return None
        text = stripped[1:].strip()
        if text:
            return text
    return None


def main() -> int:
    args = parse_args()
    lib_dir = args.source_root / "lib"
    entries: list[Entry] = []
    for path in sorted(lib_dir.rglob("*.nix")):
        relative = path.relative_to(lib_dir).as_posix()
        name = relative
        description = leading_description(path)
        entries.append(Entry(name, source_url(f"lib/{relative}"), description))
    root = "- `lib/`: Root directory for lib functions.\n"
    write_fragment(args.output, root + render_link_list(entries, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
