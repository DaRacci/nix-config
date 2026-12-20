#!/usr/bin/env python3
"""Generate a module SOPS secret reference fragment from Nix AST."""

from __future__ import annotations

import argparse
import json
import subprocess
from pathlib import Path
from typing import Any

from docgen import page_fragment_name, source_url, write_fragment
from page_sources import (
    normalize_module_index,
    resolve_page_sources,
    source_files_for_root,
)

NixNode = dict[str, Any]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--module", help="Repo-relative module path")
    parser.add_argument("--source-root", type=Path, default=Path("."))
    parser.add_argument("--output", type=Path)
    parser.add_argument("--docs-src", type=Path, default=Path("src"))
    parser.add_argument("--module-index-json", type=Path)
    parser.add_argument("--output-dir", type=Path)
    return parser.parse_args()


def call_name(node: NixNode) -> str | None:
    if node.get("_type") != "ExprCall":
        return None
    fun = node.get("fun", {})
    if fun.get("_type") == "ExprVar":
        return fun.get("value")
    if fun.get("_type") == "ExprSelect":
        attrs = fun.get("attrs", [])
        if attrs and isinstance(attrs[-1], str):
            return attrs[-1]
    return None


def pretty_expr(node: Any) -> str:
    if not isinstance(node, dict):
        return str(node)
    node_type = node.get("_type")
    if node_type == "ExprVar":
        return str(node.get("value"))
    if node_type == "ExprLiteral":
        value = node.get("value")
        if node.get("valueType") == "String":
            return json.dumps(value)
        return str(value)
    if node_type == "ExprSelect":
        base = pretty_expr(node.get("e"))
        parts = [base]
        for attr in node.get("attrs", []):
            if isinstance(attr, str):
                parts.append(f".{attr}")
            else:
                parts.append(f".${{{pretty_expr(attr)}}}")
        return "".join(parts)
    if node_type == "ExprCall":
        fun = pretty_expr(node.get("fun"))
        args = node.get("args", [])
        rendered_args = []
        for arg in args:
            text = pretty_expr(arg)
            if arg.get("_type") in {
                "ExprCall",
                "ExprConcatStrings",
                "ExprLet",
                "ExprIf",
            }:
                text = f"({text})"
            rendered_args.append(text)
        return " ".join([fun, *rendered_args])
    if node_type == "ExprConcatStrings":
        if node.get("isInterpolation"):
            parts: list[str] = []
            for elem in node.get("es", []):
                if (
                    elem.get("_type") == "ExprLiteral"
                    and elem.get("valueType") == "String"
                ):
                    parts.append(str(elem.get("value")))
                else:
                    parts.append(f"${{{pretty_expr(elem)}}}")
            return f'"{"".join(parts)}"'
        return " + ".join(pretty_expr(elem) for elem in node.get("es", []))
    if node_type == "ExprList":
        return (
            "[ " + " ".join(pretty_expr(elem) for elem in node.get("elems", [])) + " ]"
        )
    if node_type == "ExprSet":
        return "{ ... }"
    if node_type == "ExprLet":
        return pretty_expr(node.get("body"))
    if node_type == "ExprWith":
        return pretty_expr(node.get("body"))
    if node_type == "ExprAssert":
        return pretty_expr(node.get("body"))
    return f"<{node_type}>"


def pretty_name(node: Any) -> str:
    """Preserve the key expression for computed secret names."""
    if isinstance(node, str):
        return node
    if not isinstance(node, dict):
        return str(node)
    if node.get("_type") == "ExprLiteral" and node.get("valueType") == "String":
        return str(node.get("value"))
    if node.get("_type") == "ExprConcatStrings" and node.get("isInterpolation"):
        parts: list[str] = []
        for elem in node.get("es", []):
            if elem.get("_type") == "ExprLiteral" and elem.get("valueType") == "String":
                parts.append(str(elem.get("value")))
            else:
                parts.append(f"${{{pretty_expr(elem)}}}")
        return "".join(parts)
    return pretty_expr(node)


def find_computed_names(node: Any, env: dict[str, Any] | None = None) -> list[str]:
    """Find secret names built with nameValuePair or { name = ...; }."""
    env = env or {}
    names: list[str] = []

    def add(name: str) -> None:
        if name and name not in names:
            names.append(name)

    def walk(value: Any) -> None:
        if isinstance(value, list):
            for item in value:
                walk(item)
            return
        if not isinstance(value, dict):
            return
        node_type = value.get("_type")
        if (
            node_type == "ExprCall"
            and call_name(value) == "nameValuePair"
            and value.get("args")
        ):
            add(pretty_name(value["args"][0]))
        if node_type == "ExprSet":
            attrs = value.get("attrs", {})
            if "name" in attrs:
                add(pretty_name(attrs["name"]))
            for dynamic in value.get("dynamicAttrs", []):
                add(pretty_name(dynamic.get("name")))
        if node_type == "ExprVar":
            name = value.get("value")
            if name in env:
                walk(env[name])
        for child in value.values():
            walk(child)

    walk(node)
    return names


def extract_secret_names(
    node: Any, env: dict[str, Any] | None = None, depth: int = 0
) -> list[str]:
    """Extract keys declared by a secret-set expression."""
    env = env or {}
    if not isinstance(node, dict) or depth > 20:
        return []
    node_type = node.get("_type")
    if node_type == "ExprSet":
        names: list[str] = []
        for key in node.get("attrs", {}):
            if key not in names:
                names.append(key)
        for dynamic in node.get("dynamicAttrs", []):
            add = pretty_name(dynamic.get("name"))
            if add and add not in names:
                names.append(add)
        return names
    if node_type == "ExprList":
        names: list[str] = []
        for elem in node.get("elems", []):
            for name in extract_secret_names(elem, env, depth + 1):
                if name not in names:
                    names.append(name)
        return names
    if node_type == "ExprVar":
        name = node.get("value")
        if name in env:
            return extract_secret_names(env[name], env, depth + 1)
        return []
    if node_type == "ExprCall":
        name = call_name(node)
        args = node.get("args", [])
        if name == "mkIf":
            return extract_secret_names(args[-1], env, depth + 1) if args else []
        if name == "mkMerge":
            names: list[str] = []
            for arg in args:
                for item in extract_secret_names(arg, env, depth + 1):
                    if item not in names:
                        names.append(item)
            if names:
                return names
            return find_computed_names(node, env)
        return find_computed_names(node, env)
    if node_type == "ExprOpUpdate":
        names: list[str] = []
        for key in ("e1", "e2"):
            for item in extract_secret_names(node.get(key), env, depth + 1):
                if item not in names:
                    names.append(item)
        if names:
            return names
        return find_computed_names(node, env)
    if node_type in {"ExprLet", "ExprWith", "ExprAssert"}:
        return extract_secret_names(node.get("body"), env, depth + 1)
    if node_type == "ExprIf":
        names: list[str] = []
        for key in ("then", "else"):
            for item in extract_secret_names(node.get(key), env, depth + 1):
                if item not in names:
                    names.append(item)
        return names
    return find_computed_names(node, env)


def extract_sops_block(node: Any, env: dict[str, Any] | None = None) -> list[str]:
    """Find secrets declared inside a sops config expression."""
    env = env or {}
    if not isinstance(node, dict):
        return []
    node_type = node.get("_type")
    if node_type == "ExprSet":
        attrs = node.get("attrs", {})
        if "secrets" in attrs:
            return extract_secret_names(attrs["secrets"], env)
        return []
    if node_type == "ExprCall":
        name = call_name(node)
        args = node.get("args", [])
        if name == "mkIf":
            return extract_sops_block(args[-1], env) if args else []
        if name == "mkMerge":
            names: list[str] = []
            for arg in args:
                for item in extract_sops_block(arg, env):
                    if item not in names:
                        names.append(item)
            return names
    if node_type == "ExprList":
        names: list[str] = []
        for elem in node.get("elems", []):
            for item in extract_sops_block(elem, env):
                if item not in names:
                    names.append(item)
        return names
    if node_type in {"ExprLet", "ExprWith", "ExprAssert"}:
        return extract_sops_block(node.get("body"), env)
    return []


def select_path(node: NixNode) -> list[Any] | None:
    parts: list[Any] = []
    current: Any = node
    while isinstance(current, dict) and current.get("_type") == "ExprSelect":
        parts = list(current.get("attrs", [])) + parts
        current = current.get("e")
    if isinstance(current, dict) and current.get("_type") == "ExprVar":
        return [current.get("value"), *parts]
    return None


def collect_sops_refs(ast: Any) -> tuple[list[str], list[str]]:
    declared: list[str] = []
    referenced: list[str] = []

    def add_decl(node: Any, env: dict[str, Any]) -> None:
        for name in extract_sops_block(node, env):
            if name not in declared:
                declared.append(name)

    def walk(node: Any, env: dict[str, Any]) -> None:
        if isinstance(node, list):
            for item in node:
                walk(item, env)
            return
        if not isinstance(node, dict):
            return
        node_type = node.get("_type")
        if node_type == "ExprLet":
            next_env = {**env, **node.get("attrs", {})}
            for child in node.get("attrs", {}).values():
                walk(child, next_env)
            walk(node.get("body"), next_env)
            return
        if node_type == "ExprSet":
            attrs = node.get("attrs", {})
            if "sops" in attrs:
                add_decl(attrs["sops"], env)
            for dynamic in node.get("dynamicAttrs", []):
                if dynamic.get("name") and pretty_name(dynamic.get("name")) == "sops":
                    add_decl(dynamic.get("value"), env)
        if node_type == "ExprSelect":
            path = select_path(node)
            if path:
                offset = 0
                if path and path[0] == "config":
                    offset = 1
                if (
                    len(path) > offset + 2
                    and path[offset] == "sops"
                    and path[offset + 1] in {"secrets", "placeholder"}
                ):
                    raw = path[offset + 2]
                    name = pretty_name(raw)
                    if name and name not in referenced:
                        referenced.append(name)
        for child in node.values():
            walk(child, env)

    walk(ast, {})
    return declared, referenced


def escape_cell(value: str) -> str:
    return value.replace("|", "\\|").replace("\n", " ").strip()


def extract_module(source_root: Path, module: str) -> tuple[list[str], list[str]]:
    result = subprocess.run(
        [
            "nix-instantiate",
            "--store",
            "dummy://",
            "--extra-experimental-features",
            "pipe-operator",
            "--parse",
            str(source_root / module),
        ],
        capture_output=True,
        check=False,
        text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(f"nix-instantiate failed for {module}: {result.stderr}")
    ast = json.loads(result.stdout)
    return collect_sops_refs(ast)


def render_sources(entries: list[tuple[str, list[str], list[str]]]) -> str:
    rows: dict[str, dict[str, set[str]]] = {}
    for source, declared, referenced in entries:
        for name in declared:
            rows.setdefault(name, {"declared": set(), "referenced": set()})[
                "declared"
            ].add(source)
        for name in referenced:
            rows.setdefault(name, {"declared": set(), "referenced": set()})[
                "referenced"
            ].add(source)
    if not rows:
        return ""
    lines = [
        "| Secret | Role | Source |",
        "| --- | --- | --- |",
    ]
    for name in sorted(rows):
        data = rows[name]
        roles: list[str] = []
        if data["declared"]:
            roles.append("declared")
        if data["referenced"]:
            roles.append("referenced")
        sources = sorted(data["declared"] | data["referenced"])
        source_cell = ", ".join(f"[{path}]({source_url(path)})" for path in sources)
        lines.append(f"| `{escape_cell(name)}` | {', '.join(roles)} | {source_cell} |")
    lines.append("")
    return "\n".join(lines)


def render(declared: list[str], referenced: list[str], source: str) -> str:
    return render_sources([(source, declared, referenced)])


def main() -> int:
    args = parse_args()
    if args.module:
        if args.output is None:
            raise SystemExit("--output required with --module")
        declared, referenced = extract_module(args.source_root, args.module)
        write_fragment(args.output, render(declared, referenced, args.module))
        return 0

    if args.output_dir is None or args.module_index_json is None:
        raise SystemExit("--docs-src, --module-index-json and --output-dir required")
    module_index = normalize_module_index(
        json.loads(args.module_index_json.read_text(encoding="utf-8"))
    )
    for page_path in sorted(args.docs_src.rglob("*.md")):
        page = page_path.relative_to(args.docs_src).as_posix()
        if page.startswith("hosts/"):
            continue
        text = page_path.read_text(encoding="utf-8")
        if "## Secrets" not in text:
            continue
        roots = resolve_page_sources(
            page, text, args.docs_src, args.source_root, module_index
        )
        entries: list[tuple[str, list[str], list[str]]] = []
        for root in roots or []:
            for module in source_files_for_root(root, args.source_root, recursive=True):
                declared, referenced = extract_module(args.source_root, module)
                if declared or referenced:
                    entries.append((module, declared, referenced))
        output = args.output_dir / page_fragment_name(page)
        write_fragment(output, render_sources(entries))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
