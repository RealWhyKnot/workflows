#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert-Check {
    [CmdletBinding()]
    [OutputType([void])]
    param([string] $Name, [bool] $Condition)
    if ($Condition) { Write-Host "ok $Name" } else { throw "Failed: $Name" }
}

$action = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'action.yml')) -replace "`r`n", "`n"
$key = [regex]::Match($action, '(?m)^ +key: (?<key>.+)$').Groups['key'].Value
$pins = [regex]::Matches($action, '(?m)^\s+(?<tool>[A-Z_]+)_VERSION: "(?<version>[^"]+)"$')
Assert-Check -Name 'every tool has a pinned version' -Condition ($pins.Count -eq 5)
foreach ($pin in $pins) {
    $tool = $pin.Groups['tool'].Value.ToLowerInvariant() -replace '_', '-'
    $version = $pin.Groups['version'].Value
    Assert-Check -Name "the cache key names $tool $version" -Condition ($key.Contains("-$tool-$version"))
}
$named = @([regex]::Matches($key, '-(?<tool>[a-z-]+?)-(?<version>\d+\.\d+\.\d+)'))
Assert-Check -Name 'the cache key names no other tools' -Condition ($named.Count -eq $pins.Count)
Assert-Check -Name 'the cache key is per runner' -Condition (
    $key.StartsWith('lint-tools-${{ runner.os }}-${{ runner.arch }}-'))
$install = [regex]::Match($action, '(?ms)^    - name: Install lint tools\n(?<body>.*?)(?=^    - name: )')
Assert-Check -Name 'downloads run only on a cache miss' -Condition (
    $install.Success -and $install.Groups['body'].Value.Contains("if: steps.cache.outputs.cache-hit != 'true'"))
$restore = [regex]::Match($action, '(?ms)^    - name: Restore lint tools\n(?<body>.*?)(?=^    - name: )')
Assert-Check -Name 'the cache is only restored before the install' -Condition (
    $restore.Success -and $restore.Groups['body'].Value.Contains('uses: actions/cache/restore@'))
$save = [regex]::Match($action, '(?ms)^    - name: Save lint tools\n(?<body>.*?)(?=^    - name: )')
$saveBody = $save.Groups['body'].Value
Assert-Check -Name 'the tools are saved right after a fresh install' -Condition (
    $save.Success -and $save.Index -gt $install.Index -and $saveBody.Contains('uses: actions/cache/save@') -and
    $saveBody.Contains("if: steps.cache.outputs.cache-hit != 'true'") -and
    $saveBody.Contains('key: ${{ steps.cache.outputs.cache-primary-key }}'))
$cachePins = @([regex]::Matches($action, 'actions/cache/(?:restore|save)@(?<sha>[0-9a-f]{40})'))
Assert-Check -Name 'the restore and save actions share one pin' -Condition (
    $cachePins.Count -eq 2 -and $cachePins[0].Groups['sha'].Value -ceq $cachePins[1].Groups['sha'].Value)
Assert-Check -Name 'the tools reach PATH on a cache hit too' -Condition (
    $action -match '(?ms)- name: Add lint tools to PATH\n      shell: bash\n      run: \|.*GITHUB_PATH')
exit 0
