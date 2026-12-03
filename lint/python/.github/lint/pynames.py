from __future__ import annotations

import ast
import re
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from pathlib import Path

MODULE_NAME = re.compile(r"[a-z_][a-z0-9_]*")
TYPE_PARAM_NODES = frozenset({"TypeVar", "ParamSpec", "TypeVarTuple"})


def is_package(directory: Path) -> bool:
    return (directory / "__init__.py").is_file()


def check_module_names(sources: list[Path], root: Path) -> list[tuple[Path, str]]:
    findings: list[tuple[Path, str]] = []
    packages: set[Path] = set()
    for path in sources:
        if not MODULE_NAME.fullmatch(path.stem):
            findings.append((path, f"module name {path.stem!r} is lowercase with underscores"))
        directory = path.parent
        while directory not in {root, directory.parent} and is_package(directory):
            packages.add(directory)
            directory = directory.parent
    findings.extend(
        (package / "__init__.py", f"package name {package.name!r} is lowercase with underscores")
        for package in sorted(packages)
        if not MODULE_NAME.fullmatch(package.name)
    )
    return findings


def is_single_letter(name: str) -> bool:
    bare = name.lstrip("_")
    return len(bare) == 1 and bare.isalpha()


def argument_bindings(arguments: ast.arguments) -> list[tuple[int, int, str]]:
    items = [*arguments.posonlyargs, *arguments.args, arguments.vararg, *arguments.kwonlyargs, arguments.kwarg]
    return [(item.lineno, item.col_offset, item.arg) for item in items if item is not None]


def import_bindings(node: ast.Import | ast.ImportFrom) -> list[tuple[int, int, str]]:
    bindings: list[tuple[int, int, str]] = []
    for alias in node.names:
        if alias.asname is not None:
            bound = alias.asname
        elif isinstance(node, ast.ImportFrom):
            bound = "" if alias.name == "*" else alias.name
        else:
            bound = "" if "." in alias.name else alias.name
        if bound:
            bindings.append((alias.lineno, alias.col_offset, bound))
    return bindings


def pattern_bindings(node: ast.AST) -> list[tuple[int, int, str]]:
    if isinstance(node, ast.MatchAs | ast.MatchStar) and node.name:
        return [(node.lineno, node.col_offset, node.name)]
    if isinstance(node, ast.MatchMapping) and node.rest:
        return [(node.lineno, node.col_offset, node.rest)]
    if type(node).__name__ in TYPE_PARAM_NODES:
        name = getattr(node, "name", None)
        line = getattr(node, "lineno", None)
        column = getattr(node, "col_offset", None)
        if isinstance(name, str) and isinstance(line, int) and isinstance(column, int):
            return [(line, column, name)]
    return []


def node_bindings(node: ast.AST) -> list[tuple[int, int, str]]:
    bindings: list[tuple[int, int, str]] = []
    if isinstance(node, ast.FunctionDef | ast.AsyncFunctionDef):
        bindings.append((node.lineno, node.col_offset, node.name))
        bindings.extend(argument_bindings(node.args))
    elif isinstance(node, ast.Lambda):
        bindings.extend(argument_bindings(node.args))
    elif isinstance(node, ast.ClassDef):
        bindings.append((node.lineno, node.col_offset, node.name))
    elif isinstance(node, ast.Name) and isinstance(node.ctx, ast.Store):
        bindings.append((node.lineno, node.col_offset, node.id))
    elif isinstance(node, ast.ExceptHandler) and node.name:
        bindings.append((node.lineno, node.col_offset, node.name))
    elif isinstance(node, ast.Import | ast.ImportFrom):
        bindings.extend(import_bindings(node))
    else:
        bindings.extend(pattern_bindings(node))
    return bindings


def check_single_letter_names(tree: ast.AST) -> list[tuple[int, int, str]]:
    seen: set[tuple[int, int, str]] = set()
    for node in ast.walk(tree):
        for line, column, name in node_bindings(node):
            if is_single_letter(name):
                seen.add((line, column, name))
    return [(line, column, f"single-letter name '{name}'; spell the name out") for line, column, name in sorted(seen)]
