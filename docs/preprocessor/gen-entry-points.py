#!/usr/bin/env python3
"""Generate per-page Entry Point fragments."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

from docgen import page_fragment_name, source_url, write_fragment
from page_sources import (
    normalize_module_index,
    resolve_page_sources,
    source_files_for_root,
)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-root", type=Path, default=Path("."))
    parser.add_argument("--docs-src", type=Path, default=Path("src"))
    parser.add_argument("--module-index-json", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    return parser.parse_args()


def render(files: list[str]) -> str:
    if not files:
        return ""
    main = files[0]
    link = source_url(main)
    lines = [f"- **Main file**: [`{main}`]({link})"]
    if len(files) > 1:
        lines.append("- **Supporting files**:")
        for path in files[1:]:
            lines.append(f"  - [`{path}`]({source_url(path)})")
    return "\n".join(lines) + "\n"


def main() -> int:
    args = parse_args()
    module_index = normalize_module_index(
        json.loads(args.module_index_json.read_text(encoding="utf-8"))
    )
    for page_path in sorted(args.docs_src.rglob("*.md")):
        page = page_path.relative_to(args.docs_src).as_posix()
        text = page_path.read_text(encoding="utf-8")
        if "## Entry Point\n" not in text and "## Entry Point\r\n" not in text:
            continue
        roots = resolve_page_sources(
            page, text, args.docs_src, args.source_root, module_index
        )
        files: list[str] = []
        for root in roots or []:
            for path in source_files_for_root(root, args.source_root):
                if path not in files:
                    files.append(path)
        output = args.output_dir / page_fragment_name(page)
        write_fragment(output, render(files))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
