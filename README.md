# workflows

[![Latest release](https://img.shields.io/github/v/release/RealWhyKnot/workflows)](https://github.com/RealWhyKnot/workflows/releases)

Shared GitHub Actions and reusable workflows I use to tag, build, and publish releases across my repos. Built around Windows-first tooling and CalVer tags (`vYYYY.M.D.N`). It isn't a general drop-in toolkit, so if you reuse any of it, pin a release tag and expect to adapt it. See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a PR.

## Picking a version

| Ref              | Points to                                        |
| ---------------- | ------------------------------------------------ |
| `@v1`            | Latest release (what my repos track)             |
| `@v2026.10.28.0` | Fixed release tag (recommended outside my repos) |
| `@<commit sha>`  | Exact commit                                     |

See [Versioning](#versioning) and the [releases page](https://github.com/RealWhyKnot/workflows/releases) for release history.

## Contents

| Workflow                                     | Purpose                                                                |
| -------------------------------------------- | ---------------------------------------------------------------------- |
| [`version-guard.yml`](#version-guardyml)     | Fails if `const string Version` appears in `Editor/` or `Runtime/`     |
| [`changelog-append.yml`](#changelog-append)  | Runs your changelog script on push and commits with a GitHub signature |
| [`nightly-beta.yml`](#nightly-beta)          | Tags a nightly beta when `main` has release-worthy changes             |
| [`nightly-beta-scripted.yml`](#nightly-beta) | Same as `nightly-beta.yml`, using your own tag-planner script          |

| Group         | Actions                                                                                                                                                                                                              |
| ------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Releases      | [`resolve-tag`](#resolve-tag), [`version-sequence`](#version-sequence), [`release-notes`](#release-notes), [`checksums`](#checksums), [`publish-release`](#publish-release), [`commit-on-branch`](#commit-on-branch) |
| Nightly betas | [`beta-gate`](#beta-gate), [`nightly-plan`](#nightly-plan), [`wait-for-ci`](#wait-for-ci)                                                                                                                            |
| Setup         | [`setup-rust`](#setup-rust), [`setup-nsis`](#setup-nsis)                                                                                                                                                             |

## Reusable workflows

Call a reusable workflow with `uses:` in a job. Each workflow sets its own runner and timeout, and inherits only the permissions your caller grants (missing permissions fail with 403).

```yaml
name: Changelog

on:
  push:
    branches: [main]

permissions:
  contents: write

jobs:
  changelog:
    uses: RealWhyKnot/workflows/.github/workflows/changelog-append.yml@v1
```

| Workflow                    | Required permissions                                                                              |
| --------------------------- | ------------------------------------------------------------------------------------------------- |
| `version-guard.yml`         | `contents: read`                                                                                  |
| `changelog-append.yml`      | `contents: write`                                                                                 |
| `nightly-beta.yml`          | `contents: write`, plus `actions: read` (`ci-workflow`) and `actions: write` (`dispatch-release`) |
| `nightly-beta-scripted.yml` | `contents: write`, `actions: write`                                                               |

### version-guard.yml

One input: `error-hint`, appended to the failure message (default: `Use PackageInfo.FindForAssembly() instead.`).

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

## Versioning

Releases use CalVer tags (`vYYYY.M.D.N`), with `v1` moving to the latest release (legacy semver tags through `v1.6.2` still work; a breaking change would introduce `v2`). Any change outside docs and this repo's own release scripts gets a release.

Inside a tagged release, reusable workflows call actions at that same tag so pinning a workflow pins its actions too (on `main`, they call `@v1`).

To cut a release, run `.github/scripts/New-Release.ps1` after pushing to `main` (add `-PlanOnly` to preview). It checks that something shippable changed, tags the next revision, and moves `v1`, which triggers `release.yml`.

## License

MIT. See [LICENSE](LICENSE).
