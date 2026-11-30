#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = Split-Path -Parent $PSScriptRoot
$files = @(git -C $root ls-files -- '*Test-*.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Could not list the PowerShell tests.' }
if ($files.Count -eq 0) { throw 'No PowerShell tests were found.' }
$pwsh = [Environment]::ProcessPath
$throttle = [Math]::Max(2, [Math]::Floor([Environment]::ProcessorCount / 2))
$run = {
    param([string] $Pwsh, [string] $Path)
    $quiet = {
        param([string] $Exe, [string] $File)
        $ErrorActionPreference = 'Continue'
        & $Exe -NoProfile -File $File 2>&1
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $lines = & $quiet $Pwsh $Path
    $code = $LASTEXITCODE
    $seconds = $watch.Elapsed.TotalSeconds
    [pscustomobject]@{ Lines = @(foreach ($line in @($lines)) { "$line" }); Code = $code; Seconds = $seconds }
}
$started = [Diagnostics.Stopwatch]::StartNew()
$timings = [System.Collections.Generic.List[object]]::new()
$jobs = @(foreach ($file in $files) {
        Start-ThreadJob -ThrottleLimit $throttle -ScriptBlock $run -ArgumentList $pwsh, (Join-Path $root $file)
    })
$failures = [System.Collections.Generic.List[string]]::new()
for ($index = 0; $index -lt $files.Count; $index++) {
    $result = @(Receive-Job -Job $jobs[$index] -Wait -AutoRemoveJob)
    if ($result.Count -ne 1) {
        $failures.Add($files[$index])
        continue
    }
    foreach ($line in $result[0].Lines) { [Console]::Out.WriteLine($line) }
    if ($result[0].Code -ne 0) { $failures.Add($files[$index]) }
    $timings.Add([pscustomobject]@{ File = $files[$index]; Seconds = $result[0].Seconds })
}
[Console]::Out.WriteLine('Slowest test scripts:')
foreach ($timing in @($timings | Sort-Object -Property Seconds -Descending | Select-Object -First 5)) {
    [Console]::Out.WriteLine(('  {0,6:N1} s {1}' -f $timing.Seconds, $timing.File))
}
$summary = 'Ran {0} scripts in {1:N1} s on {2} threads' -f $files.Count, $started.Elapsed.TotalSeconds, $throttle
[Console]::Out.WriteLine($summary)
if ($failures.Count -gt 0) {
    [Console]::Error.WriteLine("Failed: $($failures -join ', ')")
    exit 1
}
Write-Host "All $($files.Count) PowerShell test scripts passed."
exit 0
