"""Shared helpers for build-time Markdown fragments."""

from __future__ import annotations

import os
import re
from dataclasses import dataclass
from pathlib import Path

REPO_SOURCE_URL = "https://codeberg.org/Racci/nix-config/src/branch/master"


@dataclass(frozen=True)
class Entry:
    """One generated index entry."""

    name: str
    href: str
    description: str | None = None


def source_url(path: str, line: int | None = None) -> str:
    """Return a Codeberg source URL for a repository-relative path."""
    url = f"{REPO_SOURCE_URL}/{path.lstrip('/')}"
    if line is not None:
        url = f"{url}#L{line}"
    return url


def page_link(page: str, target: str) -> str:
    """Link a docs/src-relative page to another docs/src-relative target."""
    start = os.path.dirname(page)
    return os.path.relpath(target, start).replace(os.sep, "/")


def parse_title(markdown: str) -> tuple[str, str | None]:
    """Read the first H1 and split `Name - Subtitle`."""
    for line in markdown.splitlines():
        if line.startswith("# "):
            title = line[2:].strip()
            parts = re.split(r"\s+-\s+", title, maxsplit=1)
            if len(parts) == 2:
                return parts[0].strip(), parts[1].strip()
            return title, None
    raise ValueError("missing H1 title")


def render_link_list(entries: list[Entry], *, indent: int = 0) -> str:
    """Render entries as a Markdown bullet list."""
    pad = " " * indent
    lines: list[str] = []
    for entry in entries:
        suffix = f": {entry.description}" if entry.description else ""
        lines.append(f"{pad}- [{entry.name}]({entry.href}){suffix}")
    if not lines:
        return ""
    return "\n".join(lines) + "\n"


def include_path(page: str, fragment: str) -> str:
    """Return a page-relative mdBook include path for a build-root fragment."""
    return "../" * len(Path(page).parts) + fragment.lstrip("/")


def page_fragment_name(page: str) -> str:
    """Return a deterministic fragment filename for a docs page."""
    return page.removesuffix(".md").replace("/", "-") + ".md"


def write_fragment(path: Path, content: str) -> None:
    """Write a generated fragment, creating parent directories."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
