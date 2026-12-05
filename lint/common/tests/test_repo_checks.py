from __future__ import annotations

import json
import os
import secrets
import shlex
import shutil
import subprocess
import unittest
from pathlib import Path
from typing import override

from lint.common.tests.test_style_check import NO_WINDOW, SCRIPT, VENDORED, RepoCase, git, lines

WINDOWS = os.name == "nt"
REAL_GITLEAKS = shutil.which("gitleaks")
CI_IGNORED = (
    r"^\.git/",
    "(^|/)vendor/",
    "^external/source/",
    r"^docs/NOTICE\.md$",
    "^local/",
    r"^junk\.txt$",
    "^build/",
)


def find_bash() -> str | None:
    if not WINDOWS:
        return shutil.which("bash")
    git = shutil.which("git")
    if not git:
        return None
    folder = Path(git).resolve().parent
    for parent in (folder, *folder.parents):
        for relative in ("bin/bash.exe", "usr/bin/bash.exe"):
            candidate = parent / relative
            if candidate.is_file():
                return str(candidate)
    return None


BASH = find_bash()


@unittest.skipIf(not BASH, "Bash is required")
class RepoChecksTests(RepoCase):
    bin = Path()
    log = Path()

    def __init__(self, method_name: str = "runTest") -> None:
        super().__init__(method_name)
        self.environment: dict[str, str] = {}

    @override
    def setUp(self) -> None:
        super().setUp()
        self.write(
            ".github/lint/vendored-paths.txt",
            VENDORED.read_text(encoding="utf-8") + "/external/source/\n/docs/NOTICE.md\n",
        )
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.log = self.root / "calls.jsonl"
        path = str(self.bin)
        if WINDOWS:
            root = Path(BASH or "").parent.parent
            if root.name == "usr":
                root = root.parent
            path = os.pathsep.join([path, str(root / "usr" / "bin"), str(root / "cmd")])
        self.environment = dict(os.environ, PATH=path, CALL_LOG=str(self.log), CI="false")
        for key in ("GITHUB_EVENT_NAME", "CARGO_DENY_STRICT_ADVISORIES", "WORKFLOWS_ROOT"):
            _ = self.environment.pop(key, None)
        if not WINDOWS:
            for name in ("git", "mktemp", "rm", "awk", "sed", "timeout"):
                executable = shutil.which(name)
                self.assertIsNotNone(executable)
                (self.bin / name).symlink_to(executable or name)
        root_dir = shlex.quote(self.root.resolve().as_posix())
        stub_body = lines(
            "json_quote() {",
            "  local s=$1",
            r"  s=${s//\\/\\\\}",
            '  s=${s//\\"/\\\\\\"}',
            r"  s=${s//$'\n'/\\n}",
            r"  s=${s//$'\r'/\\r}",
            r"  s=${s//$'\t'/\\t}",
            '  printf \'"%s"\' "$s"',
            "}",
            "cfg=''",
            "has_cfg=0",
            "if [[ $TOOL_NAME == gitleaks && ${1:-} == dir ]]; then",
            "  prev=''",
            '  for arg in "$@"; do',
            "    if [[ $prev == --config ]]; then",
            '      IFS= read -rd "" cfg <"$arg" || true',
            "      has_cfg=1",
            "      break",
            "    fi",
            "    prev=$arg",
            "  done",
            "fi",
            'line="[$(json_quote "$TOOL_NAME")"',
            'for arg in "$@"; do',
            '  line+=",$(json_quote "$arg")"',
            "done",
            "if ((has_cfg)); then",
            '  line+=",$(json_quote "$cfg")"',
            "fi",
            "line+=']'",
            'printf \'%s\\n\' "$line" >>"$CALL_LOG"',
            "if [[ $TOOL_NAME == cargo && ${1:-} == locate-project ]]; then",
            "  manifest=${!#}",
            "  case $manifest in",
            "    rs/*) manifest=rs/Cargo.toml ;;",
            "    apex/*) manifest=apex/Cargo.toml ;;",
            "  esac",
            '  manifest="${REPO_ROOT_RESOLVED}/${manifest}"',
            "  if [[ ${OS:-} == Windows_NT ]]; then",
            r"    manifest=${manifest//\//\\}",
            "  fi",
            "  printf '%s\\n' \"$manifest\"",
            "fi",
            "if [[ $TOOL_NAME == cargo && ${1:-} == deny && -n ${FAIL_DENY_KIND:-} ]]; then",
            '  for arg in "$@"; do',
            '    if [[ $arg == "${FAIL_DENY_KIND}" ]]; then',
            "      exit 1",
            "    fi",
            "  done",
            "fi",
            'if [[ $TOOL_NAME == "${FAIL_TOOL:-}" ]]; then',
            "  exit 1",
            "fi",
            "exit 0",
        )
        for name in ("typos", "gitleaks", "actionlint", "zizmor", "cargo", "cargo-deny"):
            tool = self.bin / name
            wrapper = lines("#!/bin/bash", f"TOOL_NAME={name}", f"REPO_ROOT_RESOLVED={root_dir}") + stub_body
            _ = tool.write_bytes(wrapper.encode("utf-8"))
            tool.chmod(0o755)

    def run_runner(self) -> subprocess.CompletedProcess[str]:
        self.stage()
        return subprocess.run(
            [BASH or "bash", str(SCRIPT.with_name("repo_checks.sh"))],
            cwd=self.root,
            env=self.environment,
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
            timeout=120,
            creationflags=NO_WINDOW,
        )

    def calls(self) -> list[list[str]]:
        return [json.loads(line) for line in self.log.read_text(encoding="utf-8").splitlines()]

    def write_ci_tree(self, text: str) -> None:
        self.write(".github/lint/vendored-paths.local.txt", "/local/\n")
        self.write(".github/lint/gitleaks.toml", SCRIPT.with_name("gitleaks.toml").read_text(encoding="utf-8"))
        self.write(".gitignore", "build/\n")
        for name in (
            "source.txt",
            "vendor/skip.txt",
            "nested/vendor/skip.txt",
            "external/source/skip.txt",
            "docs/NOTICE.md",
            "local/skip.txt",
        ):
            self.write(name, text)
        for name in ("junk.txt", "build/out.txt"):
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            _ = (self.root / name).write_text(text, encoding="utf-8")
        self.environment["CI"] = "true"

    def test_ci_scan_skips_vendored_and_untracked_files_in_place(self) -> None:
        self.write_ci_tree("text\n")
        result = self.run_runner()
        self.assertEqual(result.returncode, 0, result.stderr)
        scan = next(call for call in self.calls() if call[0] == "gitleaks")
        self.assertEqual(scan[1:3], ["dir", "--config"])
        self.assertEqual(scan[-2], ".")
        self.assertTrue(scan[-1].startswith('[extend]\npath = ".github/lint/gitleaks.toml"\n'), scan[-1])
        for pattern in CI_IGNORED:
            self.assertIn(f"  '''{pattern}''',\n", scan[-1])
        self.assertNotIn("source", scan[-1].replace("external/source/", ""))

    @unittest.skipIf(not REAL_GITLEAKS, "gitleaks is required")
    def test_ci_scan_with_gitleaks_reports_only_own_files(self) -> None:
        tool = self.bin / "gitleaks"
        wrapper = lines("#!/bin/bash", f'exec "{Path(REAL_GITLEAKS or "").as_posix()}" "$@"')
        _ = tool.write_bytes(wrapper.encode("utf-8"))
        tool.chmod(0o755)
        self.write_ci_tree(f'key = "{"_".join(("ghp", secrets.token_hex(18)))}"\n')
        result = self.run_runner()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        output = (result.stdout + result.stderr).splitlines()
        self.assertEqual(sorted(line.split()[-1] for line in output if line.startswith("File:")), ["source.txt"])

    def test_hook_scans_unpushed_branches(self) -> None:
        self.write("note.txt", "hello\n")
        self.stage()
        git(
            "-C",
            str(self.root),
            "-c",
            "user.name=Test",
            "-c",
            "user.email=test@example.com",
            "commit",
            "-q",
            "-m",
            "init",
        )
        result = self.run_runner()
        self.assertEqual(result.returncode, 0, result.stderr)
        scans = [call for call in self.calls() if call[0] == "gitleaks"]
        self.assertEqual([scan[1] for scan in scans], ["dir", "git"])
        self.assertIn("--log-opts=--branches --not --remotes", scans[1])
        self.assertIn("--ignore-gitleaks-allow", scans[1])

    def test_local_runs_gitleaks_dir_and_skips_git_without_unpushed_commits(self) -> None:
        result = self.run_runner()
        self.assertEqual(result.returncode, 0, result.stderr)
        scans = [call for call in self.calls() if call[0] == "gitleaks"]
        self.assertEqual([scan[1] for scan in scans], ["dir"])
        self.assertIn("--ignore-gitleaks-allow", scans[0])

    def test_missing_vendored_list_explains_setup(self) -> None:
        (self.root / ".github/lint/vendored-paths.txt").unlink()
        result = self.run_runner()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stderr, ".github/lint/vendored-paths.txt is missing. Run Install-Lint again.\n")

    def test_invalid_vendored_entry_is_a_setup_error(self) -> None:
        self.write(".github/lint/vendored-paths.txt", lines("vendor/", "third_party"))
        result = self.run_runner()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stderr, "Invalid vendored path: third_party. Run Install-Lint again.\n")
        self.assertFalse(self.log.exists())

    def test_tools_for_missing_file_kinds_are_optional(self) -> None:
        for name in ("actionlint", "zizmor", "cargo", "cargo-deny"):
            (self.bin / name).unlink()
        result = self.run_runner()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_action_only_repo_needs_zizmor_but_not_actionlint(self) -> None:
        self.write("action.yml", "name: check\n")
        (self.bin / "actionlint").unlink()
        self.assertEqual(self.run_runner().returncode, 0)
        (self.bin / "zizmor").unlink()
        result = self.run_runner()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("zizmor is missing", result.stderr)

    def test_missing_tool_fails_with_its_name(self) -> None:
        self.write(".github/workflows/check.yml", "name: check\n")
        self.write("Cargo.toml", "[workspace]\n")
        for name in ("typos", "gitleaks", "actionlint", "zizmor", "cargo", "cargo-deny"):
            with self.subTest(name=name):
                tool = self.bin / name
                content = tool.read_bytes()
                tool.unlink()
                result = self.run_runner()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f"{name} is missing", result.stderr)
                _ = tool.write_bytes(content)
                tool.chmod(0o755)

    def test_findings_fail_the_runner(self) -> None:
        self.write(".github/workflows/check.yml", "name: check\n")
        self.write("Cargo.toml", "[workspace]\n")
        for tool in ("typos", "actionlint", "zizmor", "gitleaks", "cargo"):
            with self.subTest(tool=tool):
                self.environment["FAIL_TOOL"] = tool
                self.assertNotEqual(self.run_runner().returncode, 0)

    def test_root_and_nested_workspaces_are_checked_once(self) -> None:
        for name in ("Cargo.toml", "rs/Cargo.toml", "rs/member/Cargo.toml", "apex/Cargo.toml", "vendor/Cargo.toml"):
            self.write(name, "[workspace]\n")
        result = self.run_runner()
        self.assertEqual(result.returncode, 0, result.stderr)
        scans = [call for call in self.calls() if call[:2] == ["cargo", "deny"]]
        manifests = {call[call.index("--manifest-path") + 1] for call in scans}
        expected = {str(self.root / name) for name in ("Cargo.toml", "rs/Cargo.toml", "apex/Cargo.toml")}
        self.assertEqual(manifests, expected)
        self.assertEqual(len(scans), 2 * len(expected))
        checks = {tuple(call[call.index("check") + 1 :]) for call in scans}
        self.assertEqual(checks, {("bans", "licenses", "sources"), ("advisories",)})

    def test_cargo_deny_advisories_warns_by_default_and_fails_when_strict(self) -> None:
        self.write("Cargo.toml", "[workspace]\n")
        self.environment["FAIL_DENY_KIND"] = "bans"
        self.assertNotEqual(self.run_runner().returncode, 0)

        self.environment["FAIL_DENY_KIND"] = "advisories"
        local_result = self.run_runner()
        self.assertEqual(local_result.returncode, 0, local_result.stderr)
        self.assertIn("WARN: cargo-deny advisories check failed for", local_result.stderr)

        self.environment["CI"] = "true"
        ci_result = self.run_runner()
        self.assertEqual(ci_result.returncode, 0, ci_result.stderr)
        self.assertIn("::warning::cargo-deny advisories check failed for", ci_result.stdout)

        self.environment["GITHUB_EVENT_NAME"] = "schedule"
        self.assertNotEqual(self.run_runner().returncode, 0)

        self.environment["GITHUB_EVENT_NAME"] = "workflow_dispatch"
        self.assertNotEqual(self.run_runner().returncode, 0)

        _ = self.environment.pop("GITHUB_EVENT_NAME")
        self.environment["CARGO_DENY_STRICT_ADVISORIES"] = "1"
        self.assertNotEqual(self.run_runner().returncode, 0)

    def test_local_workflow_syntax_and_conformance_discovery(self) -> None:
        self.write(".github/workflows/ci.yml", "name: ci\n")
        wf = self.root.parent / f"{self.root.name}-wf"
        try:
            for rel in ("workflow-syntax/Assert-WorkflowSyntax.ps1", "conformance/Assert-Conformance.ps1"):
                script = wf / rel
                script.parent.mkdir(parents=True, exist_ok=True)
                _ = script.write_text("", encoding="utf-8")
            pwsh = self.bin / "pwsh"
            wrapper = (self.bin / "typos").read_text(encoding="utf-8").replace("TOOL_NAME=typos", "TOOL_NAME=pwsh", 1)
            _ = pwsh.write_bytes(wrapper.encode("utf-8"))
            pwsh.chmod(0o755)
            self.environment["WORKFLOWS_ROOT"] = wf.as_posix()

            local_result = self.run_runner()
            self.assertEqual(local_result.returncode, 0, local_result.stderr)
            pwsh_calls = [call for call in self.calls() if call[0] == "pwsh"]
            self.assertEqual(len(pwsh_calls), 2)
            self.assertIn(f"{wf.as_posix()}/workflow-syntax/Assert-WorkflowSyntax.ps1", pwsh_calls[0])
            self.assertIn(f"{wf.as_posix()}/conformance/Assert-Conformance.ps1", pwsh_calls[1])
            self.assertIn("-Pins", pwsh_calls[1])
            self.assertIn("-LintBaseline", pwsh_calls[1])

            self.log.unlink()
            self.environment["CI"] = "true"
            ci_result = self.run_runner()
            self.assertEqual(ci_result.returncode, 0, ci_result.stderr)
            self.assertEqual([call for call in self.calls() if call[0] == "pwsh"], [])
        finally:
            shutil.rmtree(wf, ignore_errors=True)

    def test_actions_are_checked_without_workflows(self) -> None:
        self.write("custom/action.yml", "name: custom\n")
        result = self.run_runner()
        self.assertEqual(result.returncode, 0, result.stderr)
        scan = next(call for call in self.calls() if call[0] == "zizmor")
        self.assertIn("custom/action.yml", scan)
        self.assertIn("--offline", scan)

    def test_windows_runs_natively_without_wsl(self) -> None:
        _ = self.environment.pop("LINT_WSL_DISTRO", None)
        program = 'OSTYPE=msys; source "${1}"'
        self.stage()
        result = subprocess.run(
            [BASH or "bash", "-c", program, "bash", str(SCRIPT.with_name("repo_checks.sh"))],
            cwd=self.root,
            env=self.environment,
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
            timeout=120,
            creationflags=NO_WINDOW,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        names = [call[0] for call in self.calls()]
        self.assertNotIn("wsl", names)
        self.assertIn("typos", names)


if __name__ == "__main__":
    _ = unittest.main()
