from __future__ import annotations

import codecs
import subprocess
import unittest

from lint.common.tests.test_style_check import GIT, RepoCase, lines

EN = "\N{EN DASH}"
EM = "\N{EM DASH}"
BACKSLASH = chr(92)
EN_FOUND = "en dash (U+2013); use a hyphen, comma or colon, or an escape in code"
EM_FOUND = "em dash (U+2014); use a hyphen, comma or colon, or an escape in code"


class DashTests(RepoCase):
    def test_literal_dashes_are_found_in_every_text_file(self) -> None:
        self.write("README.md", lines("# Title", f"Fast {EM} and small", f"Pages 1{EN}3"))
        self.write("src/app.ts", lines(f'export const label = "a {EN} b";'))
        self.write("tool.py", lines("import sys", "", f'sys.stdout.write("{EM}")'))
        self.write("data/settings.json", lines("{", f'  "title": "one {EN} two {EM} three"', "}"))
        self.write("NOTICE", lines(f"Plain text {EM} with no extension"))
        self.assert_findings(
            [
                f"NOTICE:1: {EM_FOUND}",
                f"README.md:2: {EM_FOUND}",
                f"README.md:3: {EN_FOUND}",
                f"data/settings.json:2: {EM_FOUND}",
                f"data/settings.json:2: {EN_FOUND}",
                f"src/app.ts:1: {EN_FOUND}",
                f"tool.py:3: {EM_FOUND}",
            ]
        )

    def test_escaped_dashes_pass(self) -> None:
        self.write("src/app.ts", lines(f"export const dashes = /[{BACKSLASH}u2013{BACKSLASH}u2014]/u;"))
        self.write("tool.py", lines("import sys", "", f'sys.stdout.write("{BACKSLASH}N{{EM DASH}}")'))
        self.write("README.md", lines("Plain hyphens - and double -- are fine"))
        self.assert_clean()

    def test_vendored_files_keep_upstream_dashes(self) -> None:
        self.write("vendor/notes.md", lines(f"Upstream {EM} text"))
        self.write("third_party/lib.py", lines(f'TEXT = "{EN}"'))
        self.assert_clean()

    def write_raw(self, path: str, data: bytes) -> None:
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        _ = target.write_bytes(data)
        _ = subprocess.run([GIT, "-C", str(self.root), "add", path], check=True, timeout=60)

    def test_binary_files_are_skipped(self) -> None:
        self.write_raw("assets/icon.bin", b"\x89PNG\x00\x00" + EM.encode("utf-8") + b"\x00")
        self.assert_clean()

    def test_utf16_text_with_a_bom_is_read(self) -> None:
        self.write_raw("notes/little.txt", lines("# Title", f"Fast {EM} and small").encode("utf-16"))
        self.write_raw("notes/big.txt", codecs.BOM_UTF16_BE + lines(f"Pages 1{EN}3").encode("utf-16-be"))
        self.assert_findings([f"notes/big.txt:1: {EN_FOUND}", f"notes/little.txt:2: {EM_FOUND}"])

    def test_line_numbers_count_only_newlines(self) -> None:
        self.write("notes.txt", lines("page\fbreak", "line\N{LINE SEPARATOR}separator", f"Fast {EM} and small"))
        self.assert_findings([f"notes.txt:3: {EM_FOUND}"])


if __name__ == "__main__":
    _ = unittest.main()
