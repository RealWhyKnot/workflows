from __future__ import annotations

import os
import shutil
import subprocess
import unittest

from lint.common.tests.test_repo_checks import BASH
from lint.common.tests.test_style_check import BASELINE, NO_WINDOW, RepoCase, lines

AWK = shutil.which("awk")
LANES = BASELINE / "common" / ".github" / "lint" / "pre-push-lane"
HOOK = BASELINE.parent / "hooks" / "pre-push"
WAIT_FOR = """
touch "$1.started"
for _ in $(seq 100); do
  [[ ! -f "$2.started" ]] || exit "$3"
  sleep 0.1
done
exit 9
"""


@unittest.skipIf(not BASH, "Bash is required")
class PrePushTests(RepoCase):
    def run_bash(
        self, *arguments: str, given: str = "", timeout: str | None = None
    ) -> subprocess.CompletedProcess[str]:
        self.stage()
        env = dict(os.environ)
        if timeout is not None:
            env["PRE_PUSH_TIMEOUT"] = timeout
        return subprocess.run(
            [BASH or "bash", *arguments],
            cwd=self.root,
            env=env,
            input=given,
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
            timeout=120,
            creationflags=NO_WINDOW,
        )

    def test_lanes_follow_the_installed_checkers(self) -> None:
        self.write(".github/lint/style_check.py", "")
        self.write(".github/lint/repo_checks.sh", "")
        self.write(".github/lint/rust-style.awk", "")
        self.write(".github/lint/tsconfig.base.json", "{}")
        self.write("package.json", "{}")
        self.write("prettier.config.mjs", "")
        result = self.run_bash(str(LANES))
        self.assertEqual((result.returncode, result.stdout), (0, lines("style", "repo", "typescript", "prettier")))

    def test_unknown_lane_is_a_usage_error(self) -> None:
        result = self.run_bash(str(LANES), "nonsense")
        self.assertEqual(result.returncode, 2)
        self.assertIn("Unknown lane nonsense", result.stderr)

    def test_hook_runs_lanes_together_and_reports_each_failure(self) -> None:
        self.write(
            ".github/lint/pre-push-lane",
            lines(
                "#!/usr/bin/env bash",
                "set -euo pipefail",
                "case ${1:-} in",
                "  '') printf 'first\\nsecond\\n' ;;",
                "  first) wait_for first second 0 ;;",
                "  second) printf 'second broke\\n'; wait_for second first 3 ;;",
                "esac",
            ).replace("set -euo pipefail\n", "set -euo pipefail\nwait_for() {" + WAIT_FOR + "}\n"),
        )
        self.write(
            ".githooks/pre-push.local",
            lines("#!/usr/bin/env bash", 'read -r ref; [[ "$1 ${ref%$\'\\r\'}" == "origin main abc" ]]'),
        )
        result = self.run_bash(str(HOOK), "origin", "url", given="main abc\n")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertNotIn("local failed", result.stderr)
        self.assertIn("pre-push: first passed", result.stdout)
        self.assertIn("pre-push: local passed", result.stdout)
        self.assertIn("pre-push: second failed with exit code 3:\nsecond broke", result.stderr)
        self.assertIn("pre-push: 1 lane(s) failed: second", result.stderr)

    def test_hook_needs_the_lane_script(self) -> None:
        result = self.run_bash(str(HOOK))
        self.assertEqual(result.returncode, 1)
        self.assertIn(".github/lint/pre-push-lane is missing", result.stderr)

    def test_hook_rejects_a_timeout_that_is_not_a_positive_number(self) -> None:
        self.write(".github/lint/pre-push-lane", lines("#!/usr/bin/env bash"))
        for limit in ("0", "00", "-5", "1.5", "soon"):
            result = self.run_bash(str(HOOK), timeout=limit)
            self.assertEqual(result.returncode, 1, limit)
            self.assertIn(f"PRE_PUSH_TIMEOUT must be a positive whole number of seconds, not '{limit}'", result.stderr)

    def test_hook_names_a_lane_that_ran_out_of_time(self) -> None:
        self.write(
            ".github/lint/pre-push-lane",
            lines(
                "#!/usr/bin/env bash",
                "case ${1:-} in",
                "  '') printf 'slow\\n' ;;",
                "  slow) printf 'still going\\n'; sleep 30 ;;",
                "esac",
            ),
        )
        result = self.run_bash(str(HOOK), timeout="1")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("pre-push: slow timed out after 1s:\nstill going", result.stderr)

    def test_prettier_lane_checks_only_files_git_does_not_ignore(self) -> None:
        self.write("package.json", "{}")
        self.write("prettier.config.mjs", "")
        self.write(".gitignore", lines("node_modules/", "built/"))
        self.write("src/my page.md", "")
        fake = self.root / "node_modules" / ".bin" / "prettier"
        fake.parent.mkdir(parents=True)
        _ = fake.write_bytes(lines("#!/usr/bin/env bash", "printf '%s\\n' \"$@\"").encode("utf-8"))
        fake.chmod(0o755)
        for path in ("built/out.js", "scratch/notes.md", "loose.md"):
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            _ = (self.root / path).write_bytes(b"")
        exclude = self.root / ".git" / "info" / "exclude"
        exclude.parent.mkdir(parents=True, exist_ok=True)
        _ = exclude.write_bytes(b"scratch/\n")
        result = self.run_bash(str(LANES), "prettier")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            sorted(result.stdout.splitlines()),
            sorted(
                [
                    "--check",
                    "--ignore-unknown",
                    ".gitignore",
                    "loose.md",
                    "package.json",
                    "prettier.config.mjs",
                    "src/my page.md",
                ]
            ),
        )


@unittest.skipUnless(AWK, "awk is required")
class ShellFilesTests(RepoCase):
    def test_local_vendored_list_hides_its_scripts(self) -> None:
        self.write(".github/lint/vendored-paths.txt", lines("vendor/"))
        self.write(".github/lint/vendored-paths.local.txt", lines("/upstream/"))
        self.write("upstream/run", lines("#!/usr/bin/env bash"))
        self.write("vendor/run", lines("#!/usr/bin/env bash"))
        self.write("tools/run", lines("#!/usr/bin/env bash"))
        result = subprocess.run(
            [
                AWK or "awk",
                "-f",
                str(BASELINE / "shell/.github/lint/shell-files.awk"),
                ".github/lint/vendored-paths.txt",
                "-",
            ],
            cwd=self.root,
            input=lines("upstream/run", "vendor/run", "tools/run"),
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
            timeout=60,
            creationflags=NO_WINDOW,
        )
        self.assertEqual((result.returncode, result.stdout), (0, lines("tools/run")), result.stderr)
