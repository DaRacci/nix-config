#!/usr/bin/env python3
"""Generate the host index fragment from host documentation pages."""

from __future__ import annotations

import argparse
from pathlib import Path

from docgen import Entry, page_link, parse_title, render_link_list, write_fragment


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--docs-src", type=Path, default=Path("src"))
    parser.add_argument("--page", required=True, help="Docs/src-relative page path")
    parser.add_argument("--output", type=Path, required=True)
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    page = args.page
    group_dir = args.docs_src / Path(page).parent
    entries: list[Entry] = []
    for path in sorted(group_dir.glob("*.md")):
        if path.name == "overview.md":
            continue
        name, subtitle = parse_title(path.read_text(encoding="utf-8"))
        target = path.relative_to(args.docs_src).as_posix()
        entries.append(Entry(name, page_link(page, target), subtitle))
    write_fragment(args.output, render_link_list(entries))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
