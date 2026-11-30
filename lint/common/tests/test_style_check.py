from __future__ import annotations

import functools
import shutil
import subprocess
import sys
import tempfile
import unittest
from dataclasses import dataclass
from pathlib import Path
from typing import override

BASELINE = Path(__file__).resolve().parents[2]
SCRIPT = BASELINE / "common" / ".github" / "lint" / "style_check.py"
MODULES = ("style_check.py", "style_configs.py", "style_imports.py", "style_scan.py", "style_sources.py")
VENDORED = SCRIPT.with_name("vendored-paths.txt")
LOCAL = ".github/lint/vendored-paths.local.txt"
APPROVED = ".github/lint/approved-suppressions.local.txt"
GIT = shutil.which("git") or "git"
NO_WINDOW = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0


def lines(*rows: str) -> str:
    return "\n".join(rows) + "\n"


@dataclass(frozen=True, slots=True)
class CheckResult:
    code: int
    found: list[str]


def git(*arguments: str) -> None:
    _ = subprocess.run([GIT, *arguments], check=True, timeout=60, creationflags=NO_WINDOW)


def run_tool(command: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        command, capture_output=True, text=True, encoding="utf-8", check=False, timeout=120, creationflags=NO_WINDOW
    )


@functools.cache
def empty_repository() -> tempfile.TemporaryDirectory[str]:
    folder = tempfile.TemporaryDirectory(prefix="style-check-template-")
    git("init", "-q", folder.name)
    git("-C", folder.name, "config", "core.autocrlf", "false")
    return folder


class RepoCase(unittest.TestCase):
    root = Path()

    def __init__(self, method_name: str = "runTest") -> None:
        super().__init__(method_name)
        self.unstaged: list[str] = []

    @override
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory(prefix="style-check-")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        _ = shutil.copytree(Path(empty_repository().name) / ".git", self.root / ".git")

    def write(self, path: str, text: str) -> None:
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        _ = target.write_bytes(text.encode("utf-8"))
        self.unstaged.append(path)

    def stage(self) -> None:
        present = [path for path in dict.fromkeys(self.unstaged) if (self.root / path).exists()]
        self.unstaged.clear()
        if present:
            git("-C", str(self.root), "add", "--", *present)

    def run_check(self) -> CheckResult:
        self.stage()
        result = run_tool([sys.executable, "-B", str(SCRIPT), str(self.root)])
        found = [line for line in result.stdout.splitlines() if not line.endswith(" findings")]
        return CheckResult(result.returncode, found)

    def assert_clean(self) -> None:
        result = self.run_check()
        self.assertEqual(result.found, [])
        self.assertEqual(result.code, 0)

    def assert_findings(self, expected: list[str]) -> None:
        result = self.run_check()
        self.assertEqual(result.found, expected)
        self.assertEqual(result.code, 1)


class SourceTests(RepoCase):
    def test_clean_repo_passes(self) -> None:
        self.write(
            "src/main.rs", lines("fn main() {", '    let url = "http://example.com";', '    println!("{url}");', "}")
        )
        self.write("app.py", lines("import sys", "", 'sys.stdout.write("# not a comment\\n")'))
        self.write("Program.cs", lines('var path = @"C:\\temp\\";', 'var text = $"{path} // still a string";'))
        self.assert_clean()

    def test_rust_comments_are_found_outside_strings(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "pub fn a() -> &'static str {",
                '    r#"// raw "quoted" text"#',
                "}",
                "pub fn b() {}",
                "// plain comment",
                "/* outer /* nested */ still */",
                "/// doc",
            ),
        )
        self.assert_findings(
            [
                "src/lib.rs:5: comment (GEN-29)",
                "src/lib.rs:6: comment (GEN-29)",
                "src/lib.rs:7: comment (GEN-29)",
            ]
        )

    def test_rust_safety_comment_is_allowed(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "pub fn read(pointer: *const u8) -> u8 {",
                "    // SAFETY: the caller passes a valid pointer",
                "    unsafe { *pointer }",
                "}",
            ),
        )
        self.assert_clean()

    def test_rust_lifetime_and_raw_identifier_are_not_literals(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "pub fn first<'items>(items: &'items [u8]) -> &'items u8 {",
                "    let r#type = 0;",
                "    &items[r#type]",
                "}",
                "// x",
            ),
        )
        self.assert_findings(["src/lib.rs:5: comment (GEN-29)"])

    def test_c_and_cpp_suppressions_are_found(self) -> None:
        self.write(
            "src/a.cpp",
            lines(
                "int a = b; // NOLINT(bugprone-x)",
                "// NOLINTNEXTLINE",
                "#pragma warning(disable: 4996)",
                '  #  pragma GCC diagnostic ignored "-Wunused"',
                '#pragma clang diagnostic ignored "-Wshadow"',
                "// clang-format off",
                "// cppcheck-suppress nullPointer",
                "#pragma system_header",
                "#pragma warning(push)",
                "#pragma once",
                "// a plain comment",
            ),
        )
        self.write("src/b.h", lines("/* NOLINTBEGIN */"))
        self.write("src/c.c", "int x;\n" * 700)
        self.assert_findings(
            [
                "src/a.cpp:1: lint suppression (GEN-4)",
                "src/a.cpp:2: lint suppression (GEN-4)",
                "src/a.cpp:3: lint suppression (GEN-4)",
                "src/a.cpp:4: lint suppression (GEN-4)",
                "src/a.cpp:5: lint suppression (GEN-4)",
                "src/a.cpp:6: lint suppression (GEN-4)",
                "src/a.cpp:7: lint suppression (GEN-4)",
                "src/a.cpp:8: lint suppression (GEN-4)",
                "src/b.h:1: lint suppression (GEN-4)",
            ],
        )

    def test_c_and_cpp_strings_are_not_suppressions(self) -> None:
        self.write(
            "src/a.cpp",
            lines(
                'const char* a = "NOLINT";',
                'puts("clang-format off \\" NOLINTNEXTLINE");',
                'const char* b = "x"; // NOLINT',
                'char c = \'"\'; f("x"); // NOLINT',
                'char d = \'"\'; puts("NOLINT");',
                "char e = '\\''; int f = 1'000; // it's NOLINT",
            ),
        )
        self.assert_findings(
            [
                "src/a.cpp:3: lint suppression (GEN-4)",
                "src/a.cpp:4: lint suppression (GEN-4)",
                "src/a.cpp:6: lint suppression (GEN-4)",
            ]
        )

    def test_rust_suppressions_are_found(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "#![allow(dead_code)]",
                '#[expect(clippy::unwrap_used, reason = "x")]',
                "pub fn a() {}",
                "#[cfg_attr(test, allow(unused))]",
                "pub fn b() {}",
                "#[derive(Debug)]",
                "pub struct C;",
                "#[rustfmt::skip]",
                "pub fn d() {}",
                "#[cfg_attr(rustfmt, rustfmt_skip)]",
                "pub fn e() {}",
                "#[cfg_attr(rustfmt, rustfmt::skip)]",
                "pub fn f() {}",
            ),
        )
        self.assert_findings(
            [
                "src/lib.rs:1: lint suppression (GEN-4)",
                "src/lib.rs:2: lint suppression (GEN-4)",
                "src/lib.rs:4: lint suppression (GEN-4)",
                "src/lib.rs:8: lint suppression (GEN-4)",
                "src/lib.rs:10: lint suppression (GEN-4)",
                "src/lib.rs:12: lint suppression (GEN-4)",
            ]
        )

    def test_rust_test_module_does_not_count_toward_lines(self) -> None:
        body = "pub fn a() {}\n" * 590
        tests = "#[cfg(test)]\nmod tests {\n" + "    fn t() {}\n" * 50 + "}\n"
        self.write("src/lib.rs", body + tests)
        self.assert_clean()
        self.write("src/other.rs", "pub fn a() {}\n" * 601)
        self.assert_findings(["src/other.rs: 601 lines, over 600 (GEN-15)"])

    def test_csharp_comments_and_suppressions(self) -> None:
        self.write(
            "src/App.cs",
            lines(
                'var raw = """',
                "  // inside raw",
                '  """;',
                'var nested = $"{(true ? "}" : "//")}";',
                "#pragma warning disable CA1031",
                "#region Setup",
                "// note",
                '[SuppressMessage("x", "y")]',
                "class A { }",
            ),
        )
        self.assert_findings(
            [
                "src/App.cs:5: lint suppression (GEN-4)",
                "src/App.cs:7: comment (GEN-29)",
                "src/App.cs:8: lint suppression (GEN-4)",
            ]
        )

    def test_approved_suppression_is_let_through_once(self) -> None:
        self.write(
            "src/Db.cs",
            lines(
                '[SuppressMessage("Security", "CA2100:Review SQL queries")]',
                "class A { }",
                '[SuppressMessage("Security", "CA2100:Review SQL queries")]',
                "class B { }",
                '[SuppressMessage("Design", "CA1031:Catch specific exceptions", Justification = "see CA2100")]',
                "class C { }",
            ),
        )
        self.write(APPROVED, lines("/src/Db.cs CA2100"))
        self.assert_findings(
            [
                "src/Db.cs:3: lint suppression (GEN-4)",
                "src/Db.cs:5: lint suppression (GEN-4)",
            ]
        )

    def test_approval_matches_a_wrapped_attribute_and_not_a_pragma(self) -> None:
        self.write(
            "src/Db.cs",
            lines(
                "#pragma warning disable CA2100",
                "[SuppressMessage(",
                '    "Security",',
                '    "CA2100:Review SQL queries")]',
                "class A { }",
            ),
        )
        self.write(APPROVED, lines("/src/Db.cs CA2100"))
        self.assert_findings(["src/Db.cs:1: lint suppression (GEN-4)"])

    def test_stale_approval_is_a_finding(self) -> None:
        self.write("src/Db.cs", lines("class A { }"))
        self.write(APPROVED, lines("/src/Db.cs CA2100"))
        stale = "src/Db.cs has no CA2100 suppression left; remove this line (GEN-4)"
        self.assert_findings([f"{APPROVED}:1: {stale}"])

    def test_licence_header_is_allowed(self) -> None:
        self.write("src/A.cs", lines("// SPDX-License-Identifier: GPL-3.0-or-later", "// Copyright me", "class A { }"))
        self.write("tool.py", lines("# Licensed under the GPL", "import sys"))
        self.assert_clean()

    def test_tool_directives_in_licence_header_fail(self) -> None:
        self.write("tool.py", lines("# Copyright me", "# pyright: basic", "# ruff: noqa", "import sys"))
        self.write("src/A.cs", lines("// SPDX-License-Identifier: MIT", "// <auto-generated/>", "class A { }"))
        self.write("src/lib.rs", lines("// Copyright me", "// Licensed under MIT", "pub fn a() {}"))
        self.assert_findings(
            [
                "src/A.cs:2: tool directive in the licence header (GEN-4)",
                "tool.py:2: tool directive in the licence header (GEN-4)",
                "tool.py:3: tool directive in the licence header (GEN-4)",
            ]
        )

    def test_installed_modules_pass_their_own_check(self) -> None:
        for name in MODULES:
            self.write(f".github/lint/{name}", SCRIPT.with_name(name).read_text(encoding="utf-8"))
        self.write(f".github/lint/{VENDORED.name}", VENDORED.read_text(encoding="utf-8"))
        self.assert_clean()

    def test_lint_files_at_the_root_belong_in_lint(self) -> None:
        self.write("style_check.py", SCRIPT.read_text(encoding="utf-8"))
        self.write("vendored-paths.txt", VENDORED.read_text(encoding="utf-8"))
        self.write("vendored-paths.local.txt", lines("upstream-lib/"))
        self.write("PSScriptAnalyzerSettings.psd1", lines("@{}"))
        self.write("tsconfig.base.json", lines("{}"))
        self.write("scripts/PSScriptAnalyzerSettings.psd1", lines("@{}"))
        self.write(".github/lint/PSScriptAnalyzerSettings.psd1", lines("@{}"))
        self.write(".github/lint/tsconfig.base.json", lines("{}"))
        self.write(".lint/style_scan.py", SCRIPT.with_name("style_scan.py").read_text(encoding="utf-8"))
        self.write(".lint/CSharpStyle/Program.cs", lines("return 0;"))
        self.assert_findings(
            [
                ".lint/CSharpStyle/Program.cs: belongs in .github/lint/ (GEN-5)",
                ".lint/style_scan.py: belongs in .github/lint/ (GEN-5)",
                "PSScriptAnalyzerSettings.psd1: belongs in .github/lint/ (GEN-5)",
                "scripts/PSScriptAnalyzerSettings.psd1: nested lint or format config overrides the baseline (GEN-5)",
                "style_check.py: belongs in .github/lint/ (GEN-5)",
                "tsconfig.base.json: belongs in .github/lint/ (GEN-5)",
                "vendored-paths.local.txt: belongs in .github/lint/ (GEN-5)",
                "vendored-paths.txt: belongs in .github/lint/ (GEN-5)",
            ]
        )

    def test_python_comments_docstrings_and_noqa(self) -> None:
        self.write(
            "tool.py",
            lines(
                "#!/usr/bin/env python3",
                "# -*- coding: utf-8 -*-",
                '"""Module docstring."""',
                "import os  # noqa: F401",
                "",
                "",
                "def f() -> str:",
                '    """Doc."""',
                '    return "#"',
            ),
        )
        self.assert_findings(
            [
                "tool.py:3: docstring or string used as a comment (GEN-29)",
                "tool.py:4: comment (GEN-29)",
                "tool.py:8: docstring or string used as a comment (GEN-29)",
            ]
        )

    def test_extensionless_scripts_are_classified_by_shebang(self) -> None:
        self.write(".githooks/pre-push", "#!/usr/bin/env bash\n" + "true\n" * 601)
        self.write("bin/run", lines("#!/usr/bin/env python3", "# comment"))
        self.write("deploy.sh.tpl", "#!/bin/sh\n" + "true\n" * 601)
        self.write("README", lines("# Title"))
        self.assert_findings(
            [
                ".githooks/pre-push: 602 lines, over 600 (GEN-15)",
                "bin/run:2: comment (GEN-29)",
                "deploy.sh.tpl: 602 lines, over 600 (GEN-15)",
            ]
        )

    def test_long_files_in_every_language(self) -> None:
        self.write("web/app.ts", "export {};\n" * 601)
        self.write("tools/Run.ps1", "$x = 1\n" * 601)
        self.write("web/page.astro", "---\n" * 601)
        self.write("web/theme.css", "a {}\n" * 601)
        self.assert_findings(
            [
                "tools/Run.ps1: 601 lines, over 600 (GEN-15)",
                "web/app.ts: 601 lines, over 600 (GEN-15)",
                "web/page.astro: 601 lines, over 600 (GEN-15)",
                "web/theme.css: 601 lines, over 600 (GEN-15)",
            ]
        )

    def test_preprocessor_files_fail(self) -> None:
        self.write("web/theme.scss", lines("a { b: c; }"))
        self.write("web/old.less", lines("a { b: c; }"))
        self.write("web/plain.css", lines("a { b: c; }"))
        self.assert_findings(
            [
                "web/old.less: Sass, Less or Stylus file; write plain CSS (CSS-10)",
                "web/theme.scss: Sass, Less or Stylus file; write plain CSS (CSS-10)",
            ]
        )


class VendoredPathTests(RepoCase):
    def test_vendored_paths_are_skipped(self) -> None:
        self.write("vendor/lib.rs", lines("// upstream"))
        self.write("deep/third_party/x.py", lines("# upstream"))
        self.write(".yarn/releases/yarn-4.cjs", "x;\n" * 700)
        self.write("src/lib/own.py", lines("# own code"))
        self.assert_findings(["src/lib/own.py:1: comment (GEN-29)"])

    def test_local_list_adds_the_repo_s_own_folders(self) -> None:
        self.write(LOCAL, lines("upstream-lib/", "", "/Packages/com.example.upstream/"))
        self.write("upstream-lib/src/a.cs", lines("// upstream"))
        self.write("deep/upstream-lib/x.py", lines("# upstream"))
        self.write("Packages/com.example.upstream/Runtime/A.cs", lines("// upstream"))
        self.write("pkg/Packages/com.example.upstream/a.py", lines("# own code"))
        self.assert_findings(["pkg/Packages/com.example.upstream/a.py:1: comment (GEN-29)"])

    def test_local_list_can_name_single_files(self) -> None:
        self.write(LOCAL, lines("/docs/NOTICE.py"))
        self.write("docs/NOTICE.py", lines("# upstream"))
        self.write("docs/NOTICE.py.bak.py", lines("# own code"))
        self.write("other/docs/NOTICE.py", lines("# own code"))
        self.assert_findings(
            [
                "docs/NOTICE.py.bak.py:1: comment (GEN-29)",
                "other/docs/NOTICE.py:1: comment (GEN-29)",
            ],
        )

    def test_folder_entry_without_slash_is_reported(self) -> None:
        self.write(LOCAL, lines("/external"))
        self.write("external/a.py", lines("x = 1"))
        self.assert_findings([f"{LOCAL}:1: /external is a folder; end it with /"])

    def test_bad_local_entry_is_a_setup_error(self) -> None:
        for entry in ("*.cs", "upstream-lib", "a/b/", "/../x/", '"x"/', "/docs/..", "/a//b"):
            with self.subTest(entry=entry):
                self.write(LOCAL, lines(entry))
                result = self.run_check()
                self.assertEqual(result.code, 2)

    def test_installed_list_must_hold_every_local_entry(self) -> None:
        lint = self.root / ".github" / "lint"
        lint.mkdir(parents=True)
        for name in (*MODULES, VENDORED.name):
            _ = shutil.copy(SCRIPT.with_name(name), lint / name)
        self.write(LOCAL, lines("upstream-lib/", "vendor/"))
        self.write("upstream-lib/a.py", lines("# upstream"))
        self.stage()
        installed = [sys.executable, "-B", str(lint / SCRIPT.name), str(self.root)]
        result = run_tool(installed)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(
            result.stdout.splitlines()[0],
            f"{LOCAL}: upstream-lib/ isn't in {VENDORED.name} yet. Run Install-Lint again (GEN-1)",
        )
        folded = lint / VENDORED.name
        _ = folded.write_text(folded.read_text(encoding="utf-8") + "upstream-lib/\n", encoding="utf-8")
        result = run_tool(installed)
        self.assertEqual((result.returncode, result.stdout), (0, ""))


class ImportTests(RepoCase):
    def test_standard_library_import_in_a_function(self) -> None:
        self.write(
            "tool.py",
            lines("def run() -> None:", "    import json", "    import numpy", "    json.dumps(numpy.zeros(1))"),
        )
        self.assert_findings(["tool.py:2: import of json inside a function; it's light (PY-14)"])

    def test_own_modules_are_heavy_only_through_their_imports(self) -> None:
        self.write("app/__init__.py", "")
        self.write("app/maths.py", lines("import numpy", "", "ZERO = numpy.zeros(1)"))
        self.write("app/heavy.py", lines("from app import maths", "", "VALUE = maths.ZERO"))
        self.write("app/light.py", lines("import json", "", "TEXT = json.dumps([])"))
        self.write(
            "app/main.py",
            lines(
                "def run() -> None:",
                "    from . import heavy",
                "    from .light import TEXT",
                "    from app import light",
                "    heavy.VALUE, TEXT, light.TEXT",
            ),
        )
        self.assert_findings(
            [
                "app/main.py:3: import of TEXT inside a function; it's light (PY-14)",
                "app/main.py:4: import of light inside a function; it's light (PY-14)",
            ]
        )

    def test_type_checking_imports_and_cycles(self) -> None:
        self.write("app/__init__.py", "")
        self.write(
            "app/first.py",
            lines(
                "from typing import TYPE_CHECKING",
                "",
                "if TYPE_CHECKING:",
                "    import numpy",
                "",
                "def run() -> None:",
                "    from app import second",
                "    second.go()",
            ),
        )
        self.write("app/second.py", lines("from app import first", "", "def go() -> None:", "    first.run()"))
        self.write("app/third.py", lines("def go() -> None:", "    from app import first", "    first.run()"))
        self.assert_findings(["app/third.py:2: import of first inside a function; it's light (PY-14)"])

    def test_a_root_init_file_is_not_a_package_name(self) -> None:
        self.write("__init__.py", "")
        self.write("tool.py", lines("def run() -> None:", "    import json", "    json.dumps([])"))
        self.assert_findings(["tool.py:2: import of json inside a function; it's light (PY-14)"])

    def test_folders_without_init_files_are_own_modules(self) -> None:
        self.write("tools/common.py", lines("import json", "", "TEXT = json.dumps([])"))
        self.write("tools/run.py", lines("def run() -> None:", "    from tools import common", "    common.TEXT"))
        self.assert_findings(["tools/run.py:2: import of common inside a function; it's light (PY-14)"])

    def test_a_file_named_like_a_standard_module_does_not_hide_it(self) -> None:
        self.write("tools/json.py", lines("import numpy", "", "ZERO = numpy.zeros(1)"))
        self.write("tools/run.py", lines("def run() -> None:", "    import json", "    json.dumps([])"))
        self.assert_findings(["tools/run.py:2: import of json inside a function; it's light (PY-14)"])

    def test_the_else_branch_of_a_type_checking_block_runs(self) -> None:
        self.write("app/__init__.py", "")
        self.write(
            "app/heavy.py",
            lines(
                "from typing import TYPE_CHECKING",
                "",
                "if TYPE_CHECKING:",
                "    pass",
                "else:",
                "    import numpy",
                "",
                "    def later() -> None:",
                "        import json",
                "        json.dumps([])",
            ),
        )
        self.write("app/main.py", lines("def run() -> None:", "    from app import heavy", "    heavy.later()"))
        self.assert_findings(["app/heavy.py:9: import of json inside a function; it's light (PY-14)"])

    def test_heaviness_through_a_cycle(self) -> None:
        self.write("app/__init__.py", "")
        self.write("app/first.py", lines("from app import second", "import numpy", "", "ZERO = numpy.zeros(1)"))
        self.write("app/second.py", lines("from app import first", "", "def go() -> None:", "    first.ZERO"))
        self.write(
            "app/main.py",
            lines("def run() -> None:", "    from app import first", "    from app import second", "    second.go()"),
        )
        self.assert_clean()

    def test_a_long_import_chain(self) -> None:
        count = 1200
        names = [f"app/m{number}.py" for number in range(count)]
        for number, name in enumerate(names):
            body = "import numpy" if number == count - 1 else f"from app import m{number + 1}"
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            _ = target.write_bytes(f"{body}\n".encode())
        _ = (self.root / "app" / "__init__.py").write_bytes(b"")
        _ = (self.root / "app" / "main.py").write_bytes(lines("def run() -> None:", "    from app import m0").encode())
        tracked = [*names, "app/__init__.py", "app/main.py"]
        _ = subprocess.run(
            [GIT, "-C", str(self.root), "update-index", "--add", "--info-only", "-z", "--stdin"],
            input="\0".join(tracked).encode("utf-8"),
            check=True,
            timeout=60,
            creationflags=NO_WINDOW,
        )
        listed = subprocess.run(
            [GIT, "-C", str(self.root), "ls-files", "-z"],
            capture_output=True,
            check=True,
            timeout=60,
            creationflags=NO_WINDOW,
        )
        self.assertEqual(sorted(listed.stdout.decode("utf-8").split("\0")[:-1]), sorted(tracked))
        self.assert_clean()


if __name__ == "__main__":
    _ = unittest.main()
