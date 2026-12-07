#!/usr/bin/env pwsh
#Requires -Version 7.6
[CmdletBinding()]
param(
    [string] $Base = '',
    [string] $TagGlob = 'v*',
    [string[]] $IgnorePaths = @(),
    [string[]] $ReleaseTypes = @(),
    [string] $OutputPath = $env:GITHUB_OUTPUT
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Set-Output {
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [System.Collections.Specialized.OrderedDictionary] $Values,
        [string] $OutputPath
    )
    foreach ($key in $Values.Keys) {
        Write-Host "$key=$($Values[$key])"
        if ($OutputPath) {
            $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
            [System.IO.File]::AppendAllText($path, "$key=$($Values[$key])" + [Environment]::NewLine)
        }
    }
}

function Split-List {
    [CmdletBinding()]
    [OutputType([string])]
    param([string[]] $Items)
    foreach ($item in $Items) {
        foreach ($part in "$item" -split '[\r\n]+') {
            $trimmed = $part.Trim()
            if ($trimmed) { $trimmed }
        }
    }
}

function ConvertTo-PathRegex {
    [CmdletBinding()]
    [OutputType([regex])]
    param([string] $Glob)
    $sb = [System.Text.StringBuilder]::new('^')
    $position = 0
    while ($position -lt $Glob.Length) {
        $rest = $Glob.Substring($position)
        if ($rest.StartsWith('**/')) { $null = $sb.Append('(?:.*/)?'); $position += 3 }
        elseif ($rest.StartsWith('**')) { $null = $sb.Append('.*'); $position += 2 }
        elseif ($rest[0] -eq '*') { $null = $sb.Append('[^/]*'); $position++ }
        elseif ($rest[0] -eq '?') { $null = $sb.Append('[^/]'); $position++ }
        else { $null = $sb.Append([regex]::Escape([string] $rest[0])); $position++ }
    }
    return [regex]::new($sb.Append('$').ToString())
}

function Complete-Gate {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([bool] $HasChanges, [string] $BaseRef, [string] $OutputPath)
    $values = [ordered]@{ has_changes = $HasChanges.ToString().ToLowerInvariant(); base = $BaseRef }
    Set-Output -Values $values -OutputPath $OutputPath
    [pscustomobject]@{ HasChanges = $HasChanges; Base = $BaseRef }
}

$DefaultIgnorePaths = @(
    '.github/**', '.githooks/**', 'docs/**', 'wiki/**', 'tests/**', 'test/**',
    '*.md', 'LICENSE*', 'NOTICE', '.gitignore', '.gitattributes', '.editorconfig', '.vscode/**'
)
$DefaultReleaseTypes = @('feat', 'fix', 'perf', 'refactor', 'revert')

$ignore = @(foreach ($glob in Split-List -Items ($DefaultIgnorePaths + $IgnorePaths)) {
        ConvertTo-PathRegex -Glob $glob
    })
$types = @(foreach ($entry in Split-List -Items $ReleaseTypes) {
        foreach ($type in $entry -split '[\s,]+') { if ($type) { $type } }
    })
if ($types.Count -eq 0) { $types = $DefaultReleaseTypes }

if ($Base) {
    $null = & git rev-parse --verify --quiet "$Base^{commit}"
    if ($LASTEXITCODE -ne 0) {
        $global:LASTEXITCODE = 0
        Write-Host "Base $Base does not exist; treating everything as new."
        Complete-Gate -HasChanges $true -BaseRef '' -OutputPath $OutputPath
        exit 0
    }
} else {
    $Base = "$(& git describe --tags --abbrev=0 --match "$TagGlob" HEAD 2>$null)".Trim()
    if ($LASTEXITCODE -ne 0 -or -not $Base) {
        $global:LASTEXITCODE = 0
        Write-Host "No tag matching $TagGlob is reachable from HEAD; shipping."
        Complete-Gate -HasChanges $true -BaseRef '' -OutputPath $OutputPath
        exit 0
    }
}

$marker = [char]1
$log = @(& git log --no-merges --no-renames --root --name-only --format=%x01%H%x09%s "$Base..HEAD")
if ($LASTEXITCODE -ne 0) { throw "git log $Base..HEAD failed ($LASTEXITCODE)" }
$commits = [System.Collections.Generic.List[object]]::new()
foreach ($line in $log | Where-Object { $_ }) {
    if ($line.StartsWith($marker)) {
        $sha, $subject = $line.Substring(1) -split "`t", 2
        $files = [System.Collections.Generic.List[string]]::new()
        $commits.Add([pscustomobject]@{ Sha = $sha; Subject = $subject; Files = $files })
    } elseif ($commits.Count -gt 0) {
        $commits[$commits.Count - 1].Files.Add($line)
    }
}

$typeRegex = '^([A-Za-z]+)(\([^)]*\))?(!)?: '
$hasShippableChanges = $false
Write-Host "Commits since ${Base}:"
foreach ($commit in $commits) {
    $subject = $commit.Subject
    $short = $commit.Sha.Substring(0, 7)
    $functional = @($commit.Files | Where-Object { $file = $_; -not ($ignore | Where-Object { $_.IsMatch($file) }) })

    $reason = $null
    if ($subject -match $typeRegex) {
        if (-not ($types -contains $Matches[1].ToLowerInvariant() -or $Matches[3])) { $reason = "type $($Matches[1])" }
    }
    if (-not $reason -and $functional.Count -eq 0) { $reason = 'only non-functional paths' }

    if ($reason) {
        Write-Host "  skip   $short $subject ($reason)"
    } else {
        Write-Host "  ships  $short $subject ($($functional.Count) functional file(s), e.g. $($functional[0]))"
        $hasShippableChanges = $true
    }
}

if (-not $hasShippableChanges) { Write-Host "No functional changes since $Base." }
Complete-Gate -HasChanges $hasShippableChanges -BaseRef $Base -OutputPath $OutputPath
exit 0
