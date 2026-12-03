#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Add-Data {
    [CmdletBinding()]
    [OutputType([void])]
    param([string] $Text)
    $null = $script:stream.Append("data $([System.Text.Encoding]::UTF8.GetByteCount($Text))`n$Text`n")
}

function New-Repo {
    [CmdletBinding()]
    [OutputType([void])]
    param()
    $script:repoCount++
    $script:repo = Join-Path $script:sandbox "repo$($script:repoCount)"
    $script:stream = [System.Text.StringBuilder]::new()
    $script:tips = @{}
    $script:trees = @{}
    $script:branchEdits = @{ main = [System.Collections.Generic.HashSet[string]]::new() }
    $script:branch = 'main'
    $script:mark = 0
    $script:dirty = $true
    New-Commit -Subject 'feat: seed' -Files @('src/app.txt')
}

function New-Commit {
    [CmdletBinding()]
    [OutputType([void])]
    param([string] $Subject, [string[]] $Files = @(), [string] $Merge = '')
    $script:mark++
    $null = $script:stream.Append("commit refs/heads/$($script:branch)`nmark :$($script:mark)`n")
    $null = $script:stream.Append("committer Test <test@example.com> $(1757000000 + $script:mark) +0000`n")
    Add-Data -Text $Subject
    $tree = @{}
    if ($script:tips.ContainsKey($script:branch)) {
        $parentMark = $script:tips[$script:branch]
        $null = $script:stream.Append("from :$parentMark`n")
        foreach ($entry in $script:trees[$parentMark].GetEnumerator()) {
            $tree[$entry.Key] = $entry.Value
        }
    }
    if ($Merge) {
        $mergeMark = $script:tips[$Merge]
        $null = $script:stream.Append("merge :$mergeMark`n")
        $mergeTree = $script:trees[$mergeMark]
        foreach ($file in $script:branchEdits[$Merge]) {
            if ($Files -contains $file) { continue }
            $content = $mergeTree[$file]
            $tree[$file] = $content
            $null = $script:branchEdits[$script:branch].Add($file)
            $path = Join-Path $script:repo $file
            $null = New-Item -ItemType Directory -Path (Split-Path $path) -Force
            [System.IO.File]::WriteAllText($path, $content)
            $null = $script:stream.Append("M 100644 inline $file`n")
            Add-Data -Text $content
        }
    }
    foreach ($file in $Files) {
        $path = Join-Path $script:repo $file
        $null = New-Item -ItemType Directory -Path (Split-Path $path) -Force
        [System.IO.File]::AppendAllText($path, [System.Guid]::NewGuid().ToString('N') + "`n")
        $content = [System.IO.File]::ReadAllText($path)
        $tree[$file] = $content
        $null = $script:branchEdits[$script:branch].Add($file)
        $null = $script:stream.Append("M 100644 inline $file`n")
        Add-Data -Text $content
    }
    $null = $script:stream.Append("`n")
    $script:trees[$script:mark] = $tree
    $script:tips[$script:branch] = $script:mark
    $script:dirty = $true
}

function Add-Tag {
    [CmdletBinding()]
    [OutputType([void])]
    param([string] $Name, [string] $Message = '')
    $tip = $script:tips[$script:branch]
    if ($Message) {
        $null = $script:stream.Append("tag $Name`nfrom :$tip`ntagger Test <test@example.com> 1757000000 +0000`n")
        Add-Data -Text $Message
    } else {
        $null = $script:stream.Append("reset refs/tags/$Name`nfrom :$tip`n`n")
    }
    $script:dirty = $true
}

function Switch-Branch {
    [CmdletBinding()]
    [OutputType([void])]
    param([string] $Name, [switch] $Create)
    if ($Create) {
        $script:tips[$Name] = $script:tips[$script:branch]
        $script:branchEdits[$Name] = [System.Collections.Generic.HashSet[string]]::new()
    }
    $script:branch = $Name
}

function Sync-Repo {
    [CmdletBinding()]
    [OutputType([void])]
    param()
    if (-not $script:dirty) { return }
    Pop-Location -ErrorAction SilentlyContinue
    $gitDir = Join-Path $script:repo '.git'
    if (Test-Path -LiteralPath $gitDir) {
        Remove-Item -LiteralPath $gitDir -Recurse -Force
    }
    $out = & git init --quiet --initial-branch=main --template= $script:repo 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git init $($script:repo) failed: $out" }
    $out = "$($script:stream)done`n" | & git -C $script:repo fast-import --quiet --done 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git fast-import into $($script:repo) failed: $out" }
    Push-Location -LiteralPath $script:repo
    $script:dirty = $false
}

function Assert-Gate {
    [CmdletBinding()]
    [OutputType([void])]
    param([string] $Name, [hashtable] $Params, [hashtable] $Expected)
    Sync-Repo
    [System.IO.File]::WriteAllText($script:outFile, '')
    $parameters = @{} + $Params
    $parameters['OutputPath'] = $script:outFile
    $null = & $script:gate @parameters *>&1
    $map = @{}
    foreach ($line in [System.IO.File]::ReadAllLines($script:outFile)) {
        if ($line -match '^([^=]+)=(.*)$') { $map[$Matches[1]] = $Matches[2] }
    }
    foreach ($key in $Expected.Keys) {
        if (-not $map.ContainsKey($key) -or $map[$key] -ne $Expected[$key]) {
            $actual = if ($map.ContainsKey($key)) { $map[$key] }
            Write-Host "FAIL  $Name -- $key was '$actual', expected '$($Expected[$key])'"
            $script:failures++
            return
        }
    }
    Write-Host "ok    $Name"
}

$script:gate = Join-Path $PSScriptRoot 'Get-BetaGate.ps1'
$script:failures = 0
$script:sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('beta-gate-' + [System.Guid]::NewGuid().ToString('N'))
$script:outFile = Join-Path $script:sandbox 'out.txt'
$script:repo = ''
$script:dirty = $false
$script:repoCount = 0

try {
    $null = New-Item -ItemType Directory -Path $script:sandbox -Force

    New-Repo
    Assert-Gate -Name 'no reachable tag ships' -Params @{} -Expected @{ has_changes = 'true'; base = '' }

    New-Repo
    New-Commit -Subject 'chore: stamp' -Files @('version.txt', 'verify.ps1')
    Add-Tag -Name 'v2026.9.9.0-beta' -Message 'beta'
    Assert-Gate -Name 'a tag on HEAD ships nothing, even with root files matching the tag glob' -Params @{} -Expected @{
        has_changes = 'false'; base = 'v2026.9.9.0-beta'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'ci: move the build step' -Files @('src/app.txt')
    Assert-Gate -Name 'a ci commit touching source does not ship' -Params @{} -Expected @{ has_changes = 'false' }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'fix: repair the workflow' -Files @('.github/workflows/ci.yml', 'README.md')
    Assert-Gate -Name 'a fix touching only CI and root markdown does not ship' -Params @{} -Expected @{
        has_changes = 'false'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'fix(core): repair the thing (2026.9.2.0-AB12)' -Files @(
        'src/app.txt', '.github/workflows/ci.yml'
    )
    Assert-Gate -Name 'a fix touching source ships' -Params @{} -Expected @{
        has_changes = 'true'; base = 'v2026.9.1.0'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'chore!: drop the old config format' -Files @('src/config.txt')
    Assert-Gate -Name 'a breaking change ships whatever its type' -Params @{} -Expected @{ has_changes = 'true' }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'chore(deps): bump a library' -Files @('package.json')
    New-Commit -Subject 'docs(changelog): auto-append entries [skip changelog]' -Files @('CHANGELOG.md')
    New-Commit -Subject 'feat: empty' -Files @()
    Assert-Gate -Name 'dependency bumps, changelog appends and empty commits do not ship' -Params @{} -Expected @{
        has_changes = 'false'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'fix: document the flag' -Files @('src/help.md')
    Assert-Gate -Name 'markdown below the root still counts' -Params @{} -Expected @{ has_changes = 'true' }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'Update the parser' -Files @('src/parser.txt')
    Assert-Gate -Name 'a non-conventional subject touching source ships' -Params @{} -Expected @{ has_changes = 'true' }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'Revert "feat: a thing"' -Files @('docs/guide.txt', 'tests/a.txt')
    Assert-Gate -Name 'a non-conventional subject touching only docs and tests does not ship' -Params @{} -Expected @{
        has_changes = 'false'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    Switch-Branch -Name 'topic' -Create
    New-Commit -Subject 'perf: faster loop' -Files @('src/loop.txt')
    Switch-Branch -Name 'main'
    New-Commit -Subject 'ci: unrelated' -Files @('.github/x.yml')
    New-Commit -Subject 'Merge branch topic' -Merge 'topic'
    Assert-Gate -Name 'commits brought in by a merge are evaluated' -Params @{} -Expected @{ has_changes = 'true' }
    $mergedTree = @(& git ls-tree -r --name-only HEAD)
    if ($LASTEXITCODE -ne 0) { throw 'git ls-tree failed' }
    if ($mergedTree -contains 'src/loop.txt') {
        Write-Host 'ok    merge commit tree includes merged branch files'
    } else {
        Write-Host 'FAIL  merge commit tree includes merged branch files -- src/loop.txt missing from HEAD'
        $script:failures++
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    Switch-Branch -Name 'topic' -Create
    New-Commit -Subject 'ci: internal refactor' -Files @('src/loop.txt')
    Switch-Branch -Name 'main'
    New-Commit -Subject 'Merge branch topic' -Merge 'topic'
    Assert-Gate -Name 'merge commit itself is skipped even with merged source files' -Params @{} -Expected @{
        has_changes = 'false'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    Assert-Gate -Name 'tag on HEAD has no changes before adding a commit' -Params @{} -Expected @{
        has_changes = 'false'; base = 'v2026.9.1.0'
    }
    New-Commit -Subject 'feat: add feature after first check' -Files @('src/feature.txt')
    Assert-Gate -Name 'adding a commit after Assert-Gate updates the gate result' -Params @{} -Expected @{
        has_changes = 'true'; base = 'v2026.9.1.0'
    }
    Add-Tag -Name 'v2026.9.2.0'
    Assert-Gate -Name 'adding a tag after Assert-Gate updates the gate result' -Params @{} -Expected @{
        has_changes = 'false'; base = 'v2026.9.2.0'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'fix: tighten a test' -Files @(
        'App.Tests/ParserTests.cs', 'main_test.go', 'internal/x/y_test.go'
    )
    Assert-Gate -Name 'repo test paths ship without an override' -Params @{} -Expected @{ has_changes = 'true' }
    Assert-Gate -Name 'ignore-paths suppresses repo test paths' -Params @{
        IgnorePaths = "App.Tests/**`n**/*_test.go"
    } -Expected @{ has_changes = 'false' }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'chore: tidy' -Files @('src/app.txt')
    Assert-Gate -Name 'release-types can widen what ships' -Params @{ ReleaseTypes = 'feat fix chore' } -Expected @{
        has_changes = 'true'
    }

    New-Repo
    Add-Tag -Name 'v2026.9.1.0'
    New-Commit -Subject 'feat: new thing' -Files @('src/new.txt')
    Add-Tag -Name 'released'
    New-Commit -Subject 'docs: notes' -Files @('docs/notes.txt')
    Assert-Gate -Name 'an explicit base is honoured' -Params @{ Base = 'released' } -Expected @{
        has_changes = 'false'; base = 'released'
    }
    Assert-Gate -Name 'a missing base ships' -Params @{ Base = 'v9999.1.1.1' } -Expected @{ has_changes = 'true' }
    Assert-Gate -Name 'the default tag-glob finds the v tag' -Params @{} -Expected @{
        has_changes = 'true'; base = 'v2026.9.1.0'
    }
    Assert-Gate -Name 'tag-glob picks which tags count as the base' -Params @{ TagGlob = 'rel*' } -Expected @{
        has_changes = 'false'; base = 'released'
    }
} finally {
    Pop-Location -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $script:sandbox) {
        Remove-Item -LiteralPath $script:sandbox -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($script:failures -gt 0) { Write-Host "`n$($script:failures) check(s) failed."; exit 1 }
Write-Host "`nAll checks passed."
exit 0
