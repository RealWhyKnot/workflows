# workflows

[![CI](https://github.com/RealWhyKnot/workflows/actions/workflows/ci.yml/badge.svg)](https://github.com/RealWhyKnot/workflows/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/RealWhyKnot/workflows)](https://github.com/RealWhyKnot/workflows/releases)

Shared GitHub Actions, reusable workflows, git hooks, and lint configs for my repos. Built for Windows-first tooling, CalVer tags (`vYYYY.M.D.N`), and a strict lint baseline with no inline suppressions. It isn't a general drop-in toolkit, so if you reuse any of it, pin a release tag and expect to adapt it. See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a PR.

## Picking a version

| Ref              | Points to                                        |
| ---------------- | ------------------------------------------------ |
| `@v1`            | Latest release (what my repos track)             |
| `@v2026.10.28.0` | Fixed release tag (recommended outside my repos) |
| `@<commit sha>`  | Exact commit                                     |

See [Versioning](#versioning) and the [releases page](https://github.com/RealWhyKnot/workflows/releases) for release history.

## Contents

| Workflow                                               | Purpose                                                                                     |
| ------------------------------------------------------ | ------------------------------------------------------------------------------------------- |
| [`commit-msg-check.yml`](#commit-msg-checkyml)         | Rejects en/em dashes, extra build stamps, bad conventional subjects, or forbidden body text |
| [`version-guard.yml`](#version-guardyml)               | Fails if `const string Version` appears in `Editor/` or `Runtime/`                          |
| [`dependabot-automerge.yml`](#dependabot-automergeyml) | Auto-merges allowed Dependabot update types                                                 |
| [`repo-checks.yml`](#repo-checksyml)                   | Runs `workflow-syntax`, `conformance`, and shared repo checks                               |
| [`changelog-append.yml`](#changelog-append)            | Runs your changelog script on push and commits with a GitHub signature                      |
| [`nightly-beta.yml`](#nightly-beta)                    | Tags a nightly beta when `main` has release-worthy changes                                  |
| [`nightly-beta-scripted.yml`](#nightly-beta)           | Same as `nightly-beta.yml`, using your own tag-planner script                               |

| Group         | Actions                                                                                                                                                                                                              |
| ------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Releases      | [`resolve-tag`](#resolve-tag), [`version-sequence`](#version-sequence), [`release-notes`](#release-notes), [`checksums`](#checksums), [`publish-release`](#publish-release), [`commit-on-branch`](#commit-on-branch) |
| Nightly betas | [`beta-gate`](#beta-gate), [`nightly-plan`](#nightly-plan), [`wait-for-ci`](#wait-for-ci)                                                                                                                            |
| Repo checks   | [`commit-subjects`](#commit-subjects), [`workflow-syntax`](#workflow-syntax), [`conformance`](#conformance)                                                                                                          |
| Setup         | [`setup-rust`](#setup-rust), [`setup-nsis`](#setup-nsis), [`setup-pssa`](#setup-pssa), [`setup-shell-tools`](#setup-shell-tools), [`setup-lint-tools`](#setup-lint-tools)                                            |

Also included: [git hooks](#hooks), [lint baselines](#lint), and a starter [Dependabot config](#dependabot).

## Reusable workflows

Call a reusable workflow with `uses:` in a job. Each workflow sets its own runner and timeout, and inherits only the permissions your caller grants (missing permissions fail with 403).

```yaml
name: Commit message check

on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

jobs:
  check:
    uses: RealWhyKnot/workflows/.github/workflows/commit-msg-check.yml@v1
```

| Workflow                                                       | Required permissions                                                                              |
| -------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| `commit-msg-check.yml`, `version-guard.yml`, `repo-checks.yml` | `contents: read`                                                                                  |
| `dependabot-automerge.yml`                                     | `contents: write`, `pull-requests: write`                                                         |
| `changelog-append.yml`                                         | `contents: write`                                                                                 |
| `nightly-beta.yml`                                             | `contents: write`, plus `actions: read` (`ci-workflow`) and `actions: write` (`dispatch-release`) |
| `nightly-beta-scripted.yml`                                    | `contents: write`, `actions: write`                                                               |

Dependabot runs start with a read-only token, so your caller job must explicitly grant `dependabot-automerge.yml` write permissions.

### commit-msg-check.yml

Rejects commit subjects containing en/em dashes or multiple CalVer build stamps. Can also enforce conventional commit subjects and block body patterns (all inputs optional). Merge and revert commits skip the conventional and body checks, though their stamps still count.

| Input                    | Default                                                                                           | Description                                                                       |
| ------------------------ | ------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| `check-stamp`            | `true`                                                                                            | Reject subjects with more than one build stamp                                    |
| `stamp-pattern`          | `\([0-9]{4}\.[0-9]+\.[0-9]+\.[0-9]+(-([A-Fa-f0-9]{4}\|beta))?\)`                                  | Regex for one stamp                                                               |
| `check-conventional`     | `false`                                                                                           | Require conventional commit subjects                                              |
| `conventional-pattern`   | `^(feat\|fix\|chore\|ci\|docs\|refactor\|revert\|test\|perf\|diag\|style)(\([a-z0-9-]+\))?!?: .+` | Conventional subject regex                                                        |
| `forbidden-body-pattern` | none                                                                                              | Block matching non-merge bodies (useful in forks to keep upstream issue refs out) |

### version-guard.yml

One input: `error-hint`, appended to the failure message (default: `Use PackageInfo.FindForAssembly() instead.`).

### dependabot-automerge.yml

Enables auto-merge on matching Dependabot PRs.

| Input          | Default                       | Description                        |
| -------------- | ----------------------------- | ---------------------------------- |
| `update-types` | `version-update:semver-patch` | Allowed update types, one per line |
| `merge-method` | `rebase`                      | `merge`, `squash`, or `rebase`     |

### repo-checks.yml

Runs [`workflow-syntax`](#workflow-syntax), [`conformance`](#conformance), and actionlint/shellcheck. If `.github/lint/repo_checks.sh` exists, it installs pinned tools via [`setup-lint-tools`](#setup-lint-tools) and runs the shared checks too; otherwise it warns (or fails when `require-repo-checks` is `true`).

| Input                 | Default | Description                                                        |
| --------------------- | ------- | ------------------------------------------------------------------ |
| `pins`                | `warn`  | Passed to `conformance`                                            |
| `lint-baseline`       | `warn`  | Passed to `conformance`                                            |
| `ignore-ecosystems`   | none    | Passed to `conformance`                                            |
| `require-repo-checks` | `false` | Fail if `.github/lint/repo_checks.sh` is missing                   |
| `actionlint`          | `true`  | Run actionlint + shellcheck when the shared runner isn't installed |

## Releases

### resolve-tag

Validates the release tag (defaulting to the triggering ref, so one step handles both tag pushes and manual re-runs) and outputs its version, channel, and commit SHA.

```yaml
- id: tag
  uses: RealWhyKnot/workflows/resolve-tag@v1
  with:
    tag: ${{ inputs.tag }}
```

| Input                | Default                                             | Description                                                               |
| -------------------- | --------------------------------------------------- | ------------------------------------------------------------------------- |
| `tag`                | triggering ref                                      | Tag to release                                                            |
| `tag-pattern`        | `^v\d{4}\.\d+\.\d+\.\d+(-([A-Fa-f0-9]{4}\|beta))?$` | Valid tag regex                                                           |
| `prerelease-pattern` | `-beta` only                                        | Prerelease tag regex (kept separate so `-A1B2` tags stay valid non-betas) |
| `require-tag-exists` | `true`                                              | Fail if the tag isn't in the checkout                                     |

| Output       | Value                                                          |
| ------------ | -------------------------------------------------------------- |
| `tag`        | Full tag                                                       |
| `version`    | Tag without leading `v`                                        |
| `prerelease` | `true` if matching `prerelease-pattern`                        |
| `channel`    | `beta` or `release`                                            |
| `sha`        | Target commit SHA (empty when `require-tag-exists` is `false`) |

### version-sequence

Verifies that a CalVer tag uses the next unused daily revision (`.0`, `.1`, `.2`, ... across all suffixes). Re-running an existing tag passes since the tag itself is excluded. Requires `fetch-depth: 0`.

```yaml
- uses: RealWhyKnot/workflows/version-sequence@v1
  with:
    tag: ${{ steps.tag.outputs.tag }}
```

| Input               | Default          | Description                                                                                |
| ------------------- | ---------------- | ------------------------------------------------------------------------------------------ |
| `tag`               | required         | Tag being released                                                                         |
| `prerelease-suffix` | `[A-Za-z0-9]{4}` | Allowed suffix regex (use `[A-Za-z0-9][A-Za-z0-9.-]*` for arbitrary suffixes like `-rc.1`) |
| `repo-root`         | workspace        | Repo to read tags from                                                                     |

### release-notes

Generates Markdown release notes from conventional commits for `gh release create`. Requires `fetch-depth: 0` and `fetch-tags: true`. Outputs the generated path as `file`.

```yaml
- name: Build release notes
  id: notes
  uses: RealWhyKnot/workflows/release-notes@v1
  with:
    tag: ${{ steps.release_tag.outputs.tag }}
    title: My App ${{ steps.release_tag.outputs.tag }}

- name: Create release
  env:
    GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  run: gh release create '${{ steps.release_tag.outputs.tag }}' --notes-file '${{ steps.notes.outputs.file }}'
```

| Input          | Default      | Description                                                                                   |
| -------------- | ------------ | --------------------------------------------------------------------------------------------- |
| `tag`          | required     | Tag being released                                                                            |
| `repository`   | calling repo | `owner/name`                                                                                  |
| `previous-tag` | auto         | Diff base (previous stable tag for stable releases, previous tag of any kind for prereleases) |
| `title`        | none         | H1 heading above the changelog                                                                |
| `extra`        | none         | Markdown appended after the changelog                                                         |

Commits are grouped into Breaking Changes (`type!:`), Features, Bug Fixes, Performance, Changes, Documentation, Build, CI, Tests, Chores, and Other. Merge commits and `[skip changelog]` entries are dropped, and trailing CalVer stamps are stripped. Authors are linked to their GitHub profiles instead of `@handle` mentions (avoiding pings and upstream fork contributor noise); bots stay plain text. Logins come from the commits API via `github.token`, falling back to `git log`.

### checksums

Hashes release archives, writes tab-separated integrity manifests (`<hash>\t<bytes>\t<name>`, lowercase SHA-256, archive row first; `.tar.gz` strips both extensions), and returns a Markdown table. Hash directly on the build runner rather than re-downloading assets (`Start-Process gh api -RedirectStandardOutput` re-encodes binary streams instead of copying raw bytes).

```yaml
- name: Checksums
  id: checksums
  uses: RealWhyKnot/workflows/checksums@v1
  with:
    archives: |
      dist/*.zip
      dist/*.tar.gz
    contents: dist/publish
```

| Input             | Default          | Description                                                     |
| ----------------- | ---------------- | --------------------------------------------------------------- |
| `archives`        | required         | Archive paths or globs, one per line (unmatched patterns fail)  |
| `contents`        | sibling dir      | Folder of extracted files listed after the archive row          |
| `manifest-suffix` | `.integrity.tsv` | Manifest filename suffix                                        |
| `manifest`        | `true`           | `false` skips writing manifest files                            |
| `units`           | `MiB`            | `MiB` (1048576) or `MB` (1000000)                               |
| `table-file`      | none             | Optional path to write the Markdown table                       |
| `sidecar`         | `false`          | `true` writes `<archive>.sha256` sidecars in `sha256sum` format |

| Output      | Value                                 |
| ----------- | ------------------------------------- |
| `sha256`    | First archive's SHA-256               |
| `manifests` | Written manifest paths, one per line  |
| `sidecars`  | Written `.sha256` paths, one per line |
| `table`     | Markdown checksum table               |

### publish-release

Creates or updates a GitHub release, uploads assets, and optionally verifies uploaded digests.

```yaml
- uses: RealWhyKnot/workflows/publish-release@v1
  with:
    tag: ${{ steps.tag.outputs.tag }}
    notes-file: ${{ steps.notes.outputs.file }}
    prerelease: ${{ steps.tag.outputs.prerelease }}
    assets: |
      dist/app.zip
      dist/app.zip.sha256
```

| Input             | Default      | Description                                                                     |
| ----------------- | ------------ | ------------------------------------------------------------------------------- |
| `tag`             | required     | Tag to publish                                                                  |
| `title`           | tag          | Release title                                                                   |
| `notes-file`      | none         | Markdown notes path                                                             |
| `assets`          | none         | Files or globs, one per line (unmatched globs are skipped)                      |
| `repository`      | calling repo | `owner/name`                                                                    |
| `target`          | none         | Target commit-ish                                                               |
| `prerelease`      | `false`      | Passes `--prerelease --latest=false`                                            |
| `draft-first`     | `false`      | Create draft, verify every asset's SHA-256 against the local file, then publish |
| `delete-existing` | `false`      | Delete an existing draft for the tag first (fails on a published release)       |
| `verify-asset`    | none         | Asset name to verify after upload                                               |
| `verify-sha256`   | none         | Expected SHA-256 for `verify-asset` (polls until readable)                      |

Use `draft-first: true` whenever a partial upload would publish an empty release or when immutable releases are enabled (GitHub locks assets and tags once published). Re-runs on an existing draft verify and publish it; re-runs on a published release only update its title and notes, failing if any listed asset is missing.

To delete a partial draft on failure (leaving published releases untouched, since immutable releases prevent reusing a deleted release's tag):

```yaml
- name: Remove a partial draft
  if: failure()
  run: |
    $draft = gh release view ${{ steps.tag.outputs.tag }} --json isDraft --jq .isDraft 2>$null
    if ($draft -eq 'true') { gh release delete ${{ steps.tag.outputs.tag }} --yes 2>$null }
    $global:LASTEXITCODE = 0
  shell: pwsh
```

### commit-on-branch

Commits files via GraphQL `createCommitOnBranch` so GitHub signs the commit (satisfying required-signatures branch rules). Uses `expectedHeadOid` to avoid overwriting concurrent pushes. Commits created with `GITHUB_TOKEN` don't trigger follow-up workflows.

```yaml
- uses: RealWhyKnot/workflows/commit-on-branch@v1
  with:
    headline: "docs(changelog): promote Unreleased to ${{ steps.tag.outputs.tag }} [skip changelog]"
    paths: |
      CHANGELOG.md
```

| Input               | Default      | Description                                      |
| ------------------- | ------------ | ------------------------------------------------ |
| `paths`             | required     | Workspace-relative files to commit, one per line |
| `headline`          | required     | Commit subject                                   |
| `body`              | none         | Commit body                                      |
| `branch`            | `main`       | Target branch                                    |
| `repository`        | calling repo | `owner/name`                                     |
| `skip-if-unchanged` | `true`       | Skip if files already match branch HEAD          |
| `verify-signature`  | `true`       | Fail if GitHub doesn't mark the commit verified  |
| `warn-on-failure`   | `false`      | Warn instead of failing the job                  |

### changelog-append

`changelog-append.yml` runs your repo's changelog script with `-Mode Append -Range ...` and commits changes via `commit-on-branch`. Keep the `if:` guard below to avoid workflow loops on manual runs or non-bot actors.

```yaml
jobs:
  append:
    if: >-
      ${{ github.event_name == 'workflow_dispatch' ||
      (github.actor != 'github-actions[bot]' &&
      !contains(github.event.head_commit.message, '[skip changelog]')) }}
    uses: RealWhyKnot/workflows/.github/workflows/changelog-append.yml@v1
    with:
      range: ${{ inputs.range }}
```

| Input             | Default                                  | Description                              |
| ----------------- | ---------------------------------------- | ---------------------------------------- |
| `range`           | push range                               | Commit range to append                   |
| `changelog-paths` | `CHANGELOG.md`                           | Maintained changelog paths, one per line |
| `script`          | `./.github/scripts/Update-Changelog.ps1` | Script that updates the changelog        |

## Nightly betas

### nightly-beta

`nightly-beta.yml` tags `vYYYY.M.D.N-beta` (using the local date in `timezone`) when `main` has changes since the last tag that pass [`beta-gate`](#beta-gate). Outputs `tag` (empty if nothing changed).

```yaml
jobs:
  tag:
    uses: RealWhyKnot/workflows/.github/workflows/nightly-beta.yml@v1
  release:
    needs: tag
    if: needs.tag.outputs.tag != ''
    permissions:
      contents: write
    uses: ./.github/workflows/release.yml
    with:
      tag: ${{ needs.tag.outputs.tag }}
```

Keep the `release` job in your own repo (or set `dispatch-release: true`, since tags pushed with `GITHUB_TOKEN` don't trigger tag-push workflows). Setting `ci-workflow` runs [`wait-for-ci`](#wait-for-ci), requires `actions: read`, and bumps the job timeout from 5 to 30 minutes.

| Input                           | Default           | Description                                                 |
| ------------------------------- | ----------------- | ----------------------------------------------------------- |
| `timezone`                      | `America/Chicago` | Calendar date time zone                                     |
| `suffix`                        | `beta`            | Prerelease suffix                                           |
| `assert-sequence`               | `true`            | Validate tag with [`version-sequence`](#version-sequence)   |
| `prerelease-suffix`             | `[A-Za-z0-9]{4}`  | Suffix regex for `version-sequence`                         |
| `dispatch-release`              | `false`           | Dispatch your `release.yml` with the new tag                |
| `ignore-paths`, `release-types` | from `beta-gate`  | Forwarded to `beta-gate`                                    |
| `ci-workflow`                   | none              | Workflow file (e.g. `ci.yml`) that must pass before tagging |

`nightly-beta-scripted.yml` works the same way for repos with a custom planner script (ANDs the planner's `has_changes`/`next_tag` with `beta-gate`). Extra inputs:

| Input                | Default                                        | Description                                            |
| -------------------- | ---------------------------------------------- | ------------------------------------------------------ |
| `runs-on`            | `windows-latest`                               | Runner label                                           |
| `planner`            | `./.github/scripts/Get-NightlyBetaPlan.ps1`    | Planner script outputting `has_changes` and `next_tag` |
| `validate-scripts`   | none                                           | Self-test scripts to run first, one per line           |
| `no-changes-message` | `No app changes since the latest release tag.` | Message when nothing changed                           |
| `dispatch-release`   | `true`                                         | Dispatch `release.yml`                                 |
| `timeout-minutes`    | `15`                                           | Job timeout (`45` with `ci-workflow`)                  |

### beta-gate

Checks whether commits since the nearest tag include release-worthy app changes. Requires `fetch-depth: 0`.

```yaml
- uses: actions/checkout@v7
  with:
    fetch-depth: 0

- id: gate
  uses: RealWhyKnot/workflows/beta-gate@v1
  with:
    ignore-paths: |
      app/tests/**
```

| Input           | Default                         | Description                                             |
| --------------- | ------------------------------- | ------------------------------------------------------- |
| `base`          | nearest tag                     | Comparison ref (missing ref passes everything)          |
| `tag-glob`      | `v*`                            | Glob for finding the nearest tag                        |
| `ignore-paths`  | none                            | Extra ignored globs, one per line                       |
| `release-types` | `feat fix perf refactor revert` | Commit types that trigger a release (replaces defaults) |

| Output        | Value                                                                              |
| ------------- | ---------------------------------------------------------------------------------- |
| `has_changes` | `true` if a commit matches `release-types` (or `!`) and touches a non-ignored path |
| `base`        | Ref compared against                                                               |

Built-in ignore paths: `.github/**`, `.githooks/**`, `docs/**`, `wiki/**`, `tests/**`, `test/**`, `*.md` (root only), `LICENSE*`, `NOTICE`, `.gitignore`, `.gitattributes`, `.editorconfig`, `.vscode/**`. Merge commits are skipped while their merged commits are checked; non-conventional subjects are judged by paths alone. Passes if no tag is reachable (including shallow checkouts), and returns false when HEAD is already tagged.

### nightly-plan

Runs `beta-gate` and computes the next `vYYYY.M.D.N-<suffix>` tag without pushing anything. Requires `fetch-depth: 0`.

```yaml
- id: plan
  uses: RealWhyKnot/workflows/nightly-plan@v1
  with:
    suffix: beta
```

| Input                                       | Default           | Description                               |
| ------------------------------------------- | ----------------- | ----------------------------------------- |
| `timezone`                                  | `America/Chicago` | Calendar date time zone                   |
| `suffix`                                    | `beta`            | Tag suffix (empty produces `vYYYY.M.D.N`) |
| `tag-glob`, `ignore-paths`, `release-types` | from `beta-gate`  | Forwarded to `beta-gate`                  |

| Output        | Value                                               |
| ------------- | --------------------------------------------------- |
| `has_changes` | `true` if `beta-gate` passed                        |
| `next_tag`    | Next tag name (empty when `has_changes` is `false`) |

### wait-for-ci

Waits for a workflow's push run on a commit and fails unless the latest attempt passes (PR runs are ignored). Needs `actions: read`. For commits without their own run (ignored paths or `GITHUB_TOKEN` bot commits), walks first-parent history to the nearest tested ancestor; human commits wait `grace-minutes` before falling back.

```yaml
- uses: RealWhyKnot/workflows/wait-for-ci@v1
  with:
    workflow: ci.yml
```

| Input             | Default           | Description                                 |
| ----------------- | ----------------- | ------------------------------------------- |
| `sha`             | triggering commit | Commit to check                             |
| `workflow`        | `ci.yml`          | Workflow filename                           |
| `repository`      | calling repo      | `owner/name`                                |
| `timeout-minutes` | `20`              | Max wait for an in-progress run             |
| `grace-minutes`   | `3`               | Wait time for a human commit's run to start |
| `max-depth`       | `30`              | Max first-parent ancestors to check         |

| Output    | Value                   |
| --------- | ----------------------- |
| `sha`     | Commit whose run passed |
| `run-url` | URL of that run         |

## Repo checks

### commit-subjects

Action version of `commit-msg-check.yml` for use inside an existing job. Same inputs plus `range` to override the commit range. Requires `fetch-depth: 0`.

```yaml
- uses: RealWhyKnot/workflows/commit-subjects@v1
  with:
    check-conventional: true
```

### workflow-syntax

Parses tracked `.ps1`/`.psm1`/`.psd1` files and inline `pwsh` workflow blocks (where `shell: pwsh` precedes `run: |`; composite `action.yml` files and `${{ }}` expressions are skipped). Also catches `2>$null` without resetting `$global:LASTEXITCODE`, and `git push` without `persist-credentials: false`. Use `root` to scan another directory.

```yaml
- uses: actions/checkout@v7
- uses: RealWhyKnot/workflows/workflow-syntax@v1
```

### conformance

Verifies a repo matches the shared setup:

- All `RealWhyKnot/workflows` refs match `shared-ref`
- Installed `.githooks/commit-msg` and `prepare-commit-msg` match [`hooks/`](#hooks) (line endings ignored; absent hooks skipped)
- A workflow calls `commit-msg-check.yml` (forks must also set `forbidden-body-pattern`)
- `.github/dependabot.yml` covers every detected ecosystem (`Cargo.toml` -> `cargo`, `.csproj`/props/`packages.config` -> `nuget`, non-Unity/VPM `package.json` -> `npm`, `requirements*.txt`/`pyproject.toml`/`Pipfile` -> `pip`, `go.mod` -> `gomod`, workflows/`action.yml` -> `github-actions`) and sets a `commit-message` prefix

```yaml
- uses: RealWhyKnot/workflows/conformance@v1
```

| Input               | Default   | Description                                                                                                     |
| ------------------- | --------- | --------------------------------------------------------------------------------------------------------------- |
| `shared-ref`        | `v1`      | Required ref for `RealWhyKnot/workflows`                                                                        |
| `pins`              | `warn`    | `warn`, `fail`, or `off` for branch-pinned or outdated third-party actions (SHA pins and local actions skipped) |
| `lint-baseline`     | `warn`    | `warn`, `fail`, or `off` for `.github/lint/*.{py,sh}` drift vs `lint/common/.github/lint/`                      |
| `ignore-ecosystems` | none      | Ecosystems intentionally omitted from Dependabot, one per line                                                  |
| `root`              | workspace | Repo path                                                                                                       |

## Setup

### setup-rust

Installs a minimal Rust toolchain (reading `rust-toolchain.toml` from `working-directory` up to repo root, falling back to `stable`) and caches cargo registry, git checkouts, and `target` by OS, toolchain, and `Cargo.lock` hash. Outputs `toolchain`.

```yaml
- uses: RealWhyKnot/workflows/setup-rust@v1
  with:
    components: rustfmt, clippy
```

| Input                   | Default               | Description                                                              |
| ----------------------- | --------------------- | ------------------------------------------------------------------------ |
| `toolchain`             | from file or `stable` | Toolchain channel                                                        |
| `components`, `targets` | none                  | Extra components/targets (comma or newline separated)                    |
| `working-directory`     | `.`                   | Starting directory for `Cargo.lock`, `target`, and `rust-toolchain.toml` |
| `cache`                 | `true`                | Set `false` to disable caching                                           |
| `cache-key`             | `cargo`               | Cache key prefix (differentiate per job when builds differ)              |

### setup-nsis

Windows only. Unless `makensis /VERSION` already matches `version` (major.minor, default `3.12`), downloads pinned NSIS archives (`3.12`) directly from SourceForge with SHA-256 verification (3 retries, 30 s apart), falling back to Chocolatey (and using Chocolatey for unpinned versions), then adds it to `PATH`.

```yaml
- uses: RealWhyKnot/workflows/setup-nsis@v1
  with:
    version: "3.12"
```

### setup-pssa

Installs PSScriptAnalyzer (`version`, default `1.25.0`) and caches its pwsh compatibility profile (which otherwise takes 6 to 8 minutes to generate on Windows runners). Keyed on OS, arch, pwsh major.minor, PSSA version, and runner image; outputs `cache-hit`.

```yaml
- uses: RealWhyKnot/workflows/setup-pssa@v1
```

### setup-shell-tools

Downloads `shellcheck` (`0.11.0`), `shfmt` (`3.14.1`), and optionally `actionlint` (`1.7.12`) on Linux x64 and Windows x64, verifies pinned SHA-256 hashes (3 retries, 30 s apart), and adds them to `PATH`. Only pinned versions are accepted.

```yaml
- uses: RealWhyKnot/workflows/setup-shell-tools@v1
  with:
    shellcheck: "0.11.0"
    shfmt: "3.14.1"
    actionlint: "1.7.12"
```

### setup-lint-tools

Installs and caches SHA-256-verified binaries on Ubuntu x64: `typos` 1.52.2, `zizmor` 1.32.0, `gitleaks` 8.30.1, `cargo-deny` 0.20.2, and `actionlint` 1.7.12.

```yaml
- uses: RealWhyKnot/workflows/setup-lint-tools@v1
- run: bash .github/lint/repo_checks.sh
  env:
    CI: "true"
```

## Repo files

### hooks

`commit-msg` blocks subjects with en/em dashes or extra build stamps (skipping conventional/body checks on merge, revert, `fixup!`, `squash!`, and `amend!` commits), and `prepare-commit-msg` appends the current stamp while leaving `fixup!`, `squash!`, and `amend!` subjects untouched. Their default pattern is tested to stay identical to `commit-subjects`.

```powershell
pwsh path/to/workflows/hooks/Install-Hooks.ps1 -RepoRoot .
```

Installs hooks into `.githooks/`, writes `hook-config` for non-default flags, and sets `core.hooksPath` to `.githooks`. Existing customized hooks and `hook-config` are preserved unless you pass `-Force` or `-ResetConfig` (and `CHECK_STAMP=0` in `hook-config` skips creating `prepare-commit-msg`). To update already-installed hooks without touching `hook-config` or a custom `pre-push`:

```powershell
pwsh path/to/workflows/hooks/Install-Hooks.ps1 -RepoRoot . -Refresh
```

| Flag                    | Effect                                                                  |
| ----------------------- | ----------------------------------------------------------------------- |
| `-StampPattern`         | Custom build-stamp regex                                                |
| `-NoStamp`              | Disable build stamps and skip `prepare-commit-msg`                      |
| `-CheckConventional`    | Require conventional commit subjects                                    |
| `-ConventionalPattern`  | Custom conventional regex                                               |
| `-ForbiddenBodyPattern` | Reject matching commit bodies                                           |
| `-VersionFile`          | Stamp file path (default: `version.txt`)                                |
| `-VersionInGitDir`      | Keep stamp file inside `.git`                                           |
| `-PrePush`              | Install the shared parallel `pre-push` hook                             |
| `-Refresh`              | Update only existing shared hooks in `.githooks/` (fails if none exist) |
| `-ResetConfig`          | Delete `.githooks/hook-config` to restore defaults                      |
| `-Force`                | Overwrite modified hooks                                                |

The shared `pre-push` hook runs all applicable lint lanes in parallel (900 s timeout per lane, override with `PRE_PUSH_TIMEOUT`) via `.github/lint/pre-push-lane`:

| Lane         | Trigger                                 | Runs                                                                       |
| ------------ | --------------------------------------- | -------------------------------------------------------------------------- |
| `style`      | `style_check.py`                        | `python -B .github/lint/style_check.py`                                    |
| `repo`       | `repo_checks.sh`                        | `bash .github/lint/repo_checks.sh`                                         |
| `shell`      | `check-shell`                           | `bash .github/lint/check-shell`                                            |
| `powershell` | `Invoke-PSLint.ps1`                     | `pwsh -File .github/lint/Invoke-PSLint.ps1`                                |
| `python`     | `pystyle.py`                            | `ruff format --check`, `ruff check --ignore-noqa`, `pyright`, `pystyle.py` |
| `rust`       | `rust-style.awk` + root workspace       | `cargo fmt --check`, `cargo clippy -D warnings`, `rust-style.awk`          |
| `csharp`     | `CSharpStyle.cs`                        | `dotnet format --verify-no-changes` (single root `.sln`) + checker         |
| `typescript` | `tsconfig.base.json` + `package.json`   | `tsc --noEmit`, `eslint --max-warnings 0`                                  |
| `css`        | `stylelint.config.mjs` + `package.json` | `stylelint` on tracked style/markup files                                  |
| `prettier`   | `prettier.config.mjs` + `package.json`  | `prettier --check .`                                                       |

Project-local binaries (`uv run --frozen`, `node_modules/.bin`) take precedence over `PATH`. Run `bash .github/lint/pre-push-lane` to list lanes or `bash .github/lint/pre-push-lane <lane>` to run one. Add repo-specific checks (like tests) in `.githooks/pre-push.local`; it runs with bash as an extra lane and receives the hook's arguments and refs on stdin.

### lint

`lint/<lang>/` holds per-language formatter and linter baselines. Install them into a repo with:

```powershell
pwsh path/to/workflows/lint/Install-Lint.ps1 -RepoRoot .
```

Language detection is automatic from tracked non-vendored files (HTML counts as CSS; Svelte/Vue/Astro count as both TypeScript and CSS), or pass `-Lang rust,csharp`. Existing modified files are kept unless you pass `-Force`. Files under `lint/<lang>/merge/` are checked against existing repo files (like `[workspace.lints]` in `Cargo.toml` or pinned devDependencies in `package.json`), and `install.psd1` handles per-repo variants or skips (such as Unity `.editorconfig` and omitting `Directory.Build.props`). Multiple `.editorconfig` files are merged automatically; conflicting keys or differing duplicate files exit `1` for manual resolution.

#### Vendored paths and local config overrides

- `lint/common/` is always installed. Put repo-specific upstream folders in `.github/lint/vendored-paths.local.txt` (`name/` matches any depth; `/path/` matches from root), then rerun `Install-Lint.ps1` so excludes update across ruff, pyright, ESLint, Stylelint, Prettier, `.editorconfig`, typos, and gitleaks.
- Extend `typos.toml` or `deny.toml` via `typos.local.toml` / `deny.local.toml` (then rerun `Install-Lint.ps1 -Force`). You can add new tables like `[default.extend-words]` or `[[licenses.exceptions]]`, or append to the shared tables below; Install-Lint stops if you repeat another shared table or a shared key. Every key must sit under a table header, and other `.local.toml` files (including `gitleaks.local.toml`) are rejected.

| File               | Extendable shared table | Appendable lists         |
| ------------------ | ----------------------- | ------------------------ |
| `typos.local.toml` | `[default]`             | `extend-ignore-re`       |
| `deny.local.toml`  | `[sources]`             | `allow-git`, `allow-org` |
| `deny.local.toml`  | `[licenses]`            | `allow`, `exceptions`    |
| `deny.local.toml`  | `[advisories]`          | `ignore`                 |

#### Included checkers

- `python -B .github/lint/style_check.py` (Python 3.11+; exit `1` on findings, `2` on config error): checks comments and inline suppressions in Rust/C#/Python, files over 600 lines, single-letter Rust generics/lifetimes/labels (`'_` and `'static` allowed), literal en/em dashes in tracked text files (including UTF-16 BOM; escapes like `\N{EN DASH}` allowed), Sass/Less/Stylus files, committed generated C#, crates missing `[workspace.lints]`, stray nested lint configs, and checkers outside `.github/lint/`.
- `bash .github/lint/repo_checks.sh`: runs `typos`, `actionlint`, `zizmor`, `gitleaks`, and `cargo-deny` natively on Git Bash, Linux, and macOS. Set `CI=true` to scan tracked files for secrets; hooks scan unpushed commits.
- `.github/lint/check-shell`: runs `shellcheck`, `shfmt`, and `shell-style.awk` (use `pwsh .github/lint/Invoke-ShellChecks.ps1` on Windows).
- ESLint bans single-letter identifiers including `_` across variables, parameters, types, enums, destructuring, and imports.
- Approve deliberate C# `[SuppressMessage]` or Rust `#[expect(...)]` (with `reason = "..."`, exact lint names, no groups/allow/crate-level/cfg_attr) in `.github/lint/approved-suppressions.local.txt` (e.g. `/src/win/devices.rs clippy::ref_as_ptr clippy::inline_always`). Stale entries fail the check.

### Dependabot

Starter `.github/dependabot.yml` (swap the second entry for your ecosystem; `chore` passes conventional checks without triggering nightly betas):

```yaml
version: 2
updates:
  - package-ecosystem: github-actions
    directory: /
    commit-message:
      prefix: chore
      include: scope
    schedule:
      interval: weekly
    open-pull-requests-limit: 3
    groups:
      actions:
        update-types: [minor, patch]
  - package-ecosystem: cargo
    directory: /
    commit-message:
      prefix: chore
      include: scope
    schedule:
      interval: weekly
    open-pull-requests-limit: 5
    groups:
      cargo:
        update-types: [minor, patch]
```

## Versioning

Releases use CalVer tags (`vYYYY.M.D.N`), with `v1` moving to the latest release (legacy semver tags through `v1.6.2` still work; a breaking change would introduce `v2`). Any change outside docs, tests, and this repo's own CI gets a release.

Inside a tagged release, reusable workflows call actions at that same tag so pinning a workflow pins its actions too (on `main`, they call `@v1`). When pinning a repo to `@v2026.10.28.0`, set `shared-ref` on `conformance` to match.

### Releasing and local CI

Run `.github/scripts/New-Release.ps1` after pushing to `main` (pass `-PlanOnly` to preview). It waits for CI, confirms non-doc/test/CI changes exist, tags the next revision, and moves `v1`, triggering `release.yml`.

CI runs the repo checks, `workflow-syntax`, and `conformance` against this repo, then lints its PowerShell, Python, TypeScript, C#, and shell code. `commits.yml` enforces conventional subjects on this repo only. Enable the local hook with `git config core.hooksPath .githooks` (needs `pwsh` with PSScriptAnalyzer, Node, `uv`, .NET 10 SDK, `shellcheck`, `shfmt`, `typos`, `gitleaks`, `actionlint`, and `zizmor`) and run it from Git Bash on Windows or any shell on Linux and macOS.

## License

MIT. See [LICENSE](LICENSE).
