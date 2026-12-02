from __future__ import annotations

import tomllib
import unittest

from lint.common.tests.test_style_check import BASELINE


class LicenseTests(unittest.TestCase):
    def test_unused_allowed_licenses_are_quiet(self) -> None:
        config = tomllib.loads((BASELINE / "rust/.github/lint/deny.toml").read_text(encoding="utf-8"))
        self.assertEqual(config["licenses"].get("unused-allowed-license"), "allow")

    def test_boost_and_jpeg_licenses_are_allowed(self) -> None:
        config = tomllib.loads((BASELINE / "rust/.github/lint/deny.toml").read_text(encoding="utf-8"))
        for license_id in ("BSL-1.0", "IJG"):
            with self.subTest(license_id=license_id):
                self.assertIn(license_id, config["licenses"]["allow"])

    def test_mpl_and_gpl3_or_later_are_the_only_copyleft_licenses(self) -> None:
        config = tomllib.loads((BASELINE / "rust/.github/lint/deny.toml").read_text(encoding="utf-8"))
        licenses = config["licenses"]
        self.assertIn("MPL-2.0", licenses["allow"])
        self.assertEqual([license_id for license_id in licenses["allow"] if "GPL" in license_id], ["GPL-3.0-or-later"])
        self.assertEqual(licenses["private"], {"ignore": True})

    def test_repo_copy_matches_the_rust_baseline(self) -> None:
        shared = (BASELINE / "rust/.github/lint/deny.toml").read_bytes()
        self.assertEqual((BASELINE.parent / ".github/lint/deny.toml").read_bytes(), shared)


if __name__ == "__main__":
    _ = unittest.main()
