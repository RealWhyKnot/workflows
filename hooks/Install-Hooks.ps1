#!/usr/bin/env pwsh
[CmdletBinding()]
param(
    [string] $RepoRoot = (Get-Location).Path,
    [string] $StampPattern = '',
    [switch] $NoStamp,
    [switch] $CheckConventional,
    [string] $ConventionalPattern = '',
    [string] $ForbiddenBodyPattern = '',
    [string] $VersionFile = '',
    [switch] $VersionInGitDir,
    [switch] $PrePush,
    [switch] $NoPrePush,
    [switch] $Refresh,
    [switch] $ResetConfig,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$configParams = @(
    'StampPattern', 'NoStamp', 'CheckConventional', 'ConventionalPattern',
    'ForbiddenBodyPattern', 'VersionFile', 'VersionInGitDir'
)
$hasConfigFlag = $false
foreach ($paramName in $configParams) {
    if ($PSBoundParameters.ContainsKey($paramName)) {
        $hasConfigFlag = $true
        break
    }
}

if ($Refresh -and ($hasConfigFlag -or $ResetConfig)) {
    throw 'Do not combine -Refresh with hook-config options or -ResetConfig.'
}
if ($ResetConfig -and $hasConfigFlag) {
    throw 'Do not combine -ResetConfig with hook-config options.'
}
if ($PrePush -and $NoPrePush) {
    throw 'Do not combine -PrePush with -NoPrePush.'
}

$root = (Resolve-Path -LiteralPath $RepoRoot).Path
$target = Join-Path $root '.githooks'
$configPath = Join-Path $target 'hook-config'
$hasExistingConfig = Test-Path -LiteralPath $configPath -PathType Leaf

$existingNoStamp = $false
if ($hasExistingConfig -and -not $hasConfigFlag -and -not $ResetConfig) {
    $existingText = [System.IO.File]::ReadAllText($configPath) -replace "`r`n", "`n"
    $existingNoStamp = $existingText -cmatch '(?m)^[ \t]*CHECK_STAMP=(?:''0''|"0"|0)[ \t]*(?:#.*)?$'
}

$hooks = @(
    if ($Refresh) {
        foreach ($shared in @('commit-msg', 'prepare-commit-msg')) {
            if (Test-Path -LiteralPath (Join-Path $target $shared) -PathType Leaf) {
                $shared
            }
        }
        if ($PrePush) { 'pre-push' }
    } else {
        $preparePath = Join-Path $target 'prepare-commit-msg'
        $skipPrepare = $NoStamp -or ($existingNoStamp -and -not (Test-Path -LiteralPath $preparePath -PathType Leaf))
        $hasPrePushLane = Test-Path -LiteralPath (Join-Path $root '.github/lint/pre-push-lane') -PathType Leaf
        'commit-msg'
        if (-not $skipPrepare) { 'prepare-commit-msg' }
        if (-not $NoPrePush -and ($PrePush -or $hasPrePushLane)) { 'pre-push' }
    }
)

if ($Refresh -and $hooks.Count -eq 0) {
    Write-Host "No shared hooks found in $target to refresh."
    exit 1
}

$null = New-Item -ItemType Directory -Path $target -Force

$overwrite = $Force -or $Refresh
foreach ($hook in $hooks) {
    $source = Join-Path $PSScriptRoot $hook
    $destination = Join-Path $target $hook
    if ((Test-Path -LiteralPath $destination -PathType Leaf) -and -not $overwrite) {
        $sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
        $isSame = $sourceHash -eq (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash
        if (-not $isSame) {
            Write-Host "$hook already exists and differs. Re-run with -Refresh to update it, or -Force to replace it."
            continue
        }
    }
    $text = [System.IO.File]::ReadAllText($source) -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($destination, $text, (New-Object System.Text.UTF8Encoding($false)))
    if ($env:OS -ne 'Windows_NT') {
        & chmod +x -- $destination
        if ($LASTEXITCODE -ne 0) { throw "Could not make $destination executable" }
    }
    Write-Host "Installed $hook"
}

if (-not $Refresh) {
    $lines = @(
        if ($NoStamp) { 'CHECK_STAMP=0' }
        if ($StampPattern) { "STAMP_PATTERN='$StampPattern'" }
        if ($CheckConventional) { 'CHECK_CONVENTIONAL=1' }
        if ($ConventionalPattern) { "CONVENTIONAL_PATTERN='$ConventionalPattern'" }
        if ($ForbiddenBodyPattern) { "FORBIDDEN_BODY_PATTERN='$ForbiddenBodyPattern'" }
        if ($VersionFile) { "VERSION_FILE='$VersionFile'" }
        if ($VersionInGitDir) { 'VERSION_IN_GITDIR=1' }
    )

    if ($lines) {
        $body = ($lines -join "`n") + "`n"
        [System.IO.File]::WriteAllText($configPath, $body, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "Wrote hook-config with $($lines.Count) setting(s)"
    } elseif ($hasExistingConfig -and ($ResetConfig -or $hasConfigFlag)) {
        Remove-Item -LiteralPath $configPath -Force
        Write-Host 'Removed hook-config; the defaults apply'
    }
}

& git -C $root config core.hooksPath .githooks
if ($LASTEXITCODE -ne 0) { throw "Could not set core.hooksPath in $root" }
Write-Host 'core.hooksPath is now .githooks'
exit 0
