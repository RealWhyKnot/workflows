#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param(
    [string] $Range = '',
    [string] $BeforeSha = '',
    [string] $AfterSha = '',
    [string] $PrBaseSha = '',
    [string] $PrHeadSha = '',
    [bool] $CheckStamp = $true,
    [string] $StampPattern = '\([0-9]{4}\.[0-9]+\.[0-9]+\.[0-9]+(-([A-Fa-f0-9]{4}|beta))?\)',
    [bool] $CheckConventional = $false,
    [string] $ConventionalPattern = '^(feat|fix|chore|ci|docs|refactor|revert|test|perf|diag|style)' +
    '(\([a-z0-9-]+\))?!?: .+',
    [string] $ForbiddenBodyPattern = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Resolve-Range {
    [CmdletBinding()]
    [OutputType([string])]
    param([string] $Range, [string] $BeforeSha, [string] $AfterSha, [string] $PrBaseSha, [string] $PrHeadSha)
    if ($Range) { return $Range }
    if ($PrBaseSha -and $PrHeadSha) { return "$PrBaseSha..$PrHeadSha" }
    if (-not $AfterSha) { return 'HEAD~1..HEAD' }
    if (-not $BeforeSha -or $BeforeSha -match '^0+$') { return "$AfterSha~1..$AfterSha" }
    return "$BeforeSha..$AfterSha"
}

$rangeArgs = @{
    Range     = $Range
    BeforeSha = $BeforeSha
    AfterSha  = $AfterSha
    PrBaseSha = $PrBaseSha
    PrHeadSha = $PrHeadSha
}
$resolved = Resolve-Range @rangeArgs
Write-Host "Validating commits in range: $resolved"

$consoleEncoding = [Console]::OutputEncoding
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
try {
    $log = @(& git log --first-parent --format='%H %s' $resolved)
    $logExit = $LASTEXITCODE
} finally {
    [Console]::OutputEncoding = $consoleEncoding
}
if ($logExit -ne 0) { throw "git log $resolved failed ($logExit)" }

$dashes = "[$([char]0x2013)$([char]0x2014)]"
$failures = 0
foreach ($line in $log) {
    if (-not $line) { continue }
    $split = $line.IndexOf(' ')
    if ($split -lt 0) { continue }
    $sha = $line.Substring(0, $split)
    $subject = $line.Substring($split + 1)
    $isMerge = $subject -match '^(Merge|Revert) '

    if ($subject -match $dashes) {
        Write-Host "::error::Commit $sha has an en or em dash in its subject; use a hyphen, comma or colon: $subject"
        $failures++
    }

    if ($CheckStamp) {
        $count = [regex]::Matches($subject, $StampPattern).Count
        if ($count -gt 1) {
            Write-Host "::error::Commit $sha carries $count build-version stamps: $subject"
            $failures++
        }
    }

    if ($CheckConventional -and -not $isMerge) {
        if ($subject -notmatch $ConventionalPattern) {
            Write-Host "::error::Commit $sha is not a conventional commit: $subject"
            $failures++
        }
    }

    if ($ForbiddenBodyPattern -and -not $isMerge) {
        $body = (& git log -1 --format='%B' $sha) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw "git log -1 $sha failed ($LASTEXITCODE)" }
        if ([regex]::IsMatch($body, $ForbiddenBodyPattern, 'IgnoreCase')) {
            Write-Host "::error::Commit $sha references an issue number or an upstream repository: $subject"
            $failures++
        }
    }
}

if ($failures -gt 0) {
    Write-Host "::error::$failures commit subject(s) failed validation. See .githooks/commit-msg for the local check."
    exit 1
}

Write-Host "All $($log.Count) commit subject(s) in $resolved pass."
exit 0
