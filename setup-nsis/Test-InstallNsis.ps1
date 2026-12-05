#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Invoke-Install {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [string[]] $Versions,
        [string] $Version = '3.12',
        [bool] $DownloadFails = $false,
        [int] $DownloadFailures = 0,
        [bool] $WrongHash = $false,
        [bool] $InstallFails = $false,
        [int] $InstallFailures = 0,
        [bool] $SeedOldInstall = $false,
        [int] $Attempts = 3,
        [int] $RetryDelaySeconds = 0
    )
    $temp = Join-Path ([System.IO.Path]::GetTempPath()) ('test-setup-nsis-' + [System.Guid]::NewGuid().ToString('N'))
    $null = [System.IO.Directory]::CreateDirectory($temp)
    $workTemp = Join-Path $temp 'tmp'
    $installRoot = Join-Path $temp 'install'
    $nsisDir = Join-Path $installRoot 'NSIS'
    $exe = Join-Path $nsisDir 'makensis.exe'
    $pathFile = Join-Path $temp 'path'
    if ($SeedOldInstall) {
        $null = [System.IO.Directory]::CreateDirectory($nsisDir)
        [System.IO.File]::WriteAllText($exe, 'old-makensis')
        [System.IO.File]::WriteAllText((Join-Path $nsisDir 'stale.txt'), 'stale')
    }
    $state = @{
        Seen             = [System.Collections.Generic.Queue[string]]::new([string[]] $Versions)
        Downloads        = [System.Collections.Generic.List[string]]::new()
        Hashes           = [System.Collections.Generic.List[string]]::new()
        Extracted        = [System.Collections.Generic.List[string]]::new()
        Installed        = [System.Collections.Generic.List[string]]::new()
        DownloadFails    = $DownloadFails
        DownloadFailures = $DownloadFailures
        WrongHash        = $WrongHash
        InstallFails     = $InstallFails
        InstallFailures  = $InstallFailures
        ExpectedUri      = 'https://downloads.sourceforge.net/project/nsis/NSIS%203/3.12/nsis-3.12.zip'
        ExpectedHash     = '56581f90db321581c5381193d796fffcf2d24b2f8fed2160a6c6a3baa67f2c4f'
    }
    $getVersion = {
        param([string] $Path)
        $null = $Path
        $state.Seen.Dequeue()
    }.GetNewClosure()
    $download = {
        param([string] $Uri, [string] $File)
        $state.Downloads.Add($Uri)
        if ($state.DownloadFails -or $state.Downloads.Count -le $state.DownloadFailures) {
            throw "download broke $($state.Downloads.Count)"
        }
        if ($Uri -ne $state.ExpectedUri) { throw "Wrong URL: $Uri" }
        [System.IO.File]::WriteAllText($File, 'zip-content')
    }.GetNewClosure()
    $getHash = {
        param([string] $File)
        $state.Hashes.Add([System.IO.Path]::GetFileName($File))
        if ([System.IO.File]::ReadAllText($File) -ne 'zip-content') { throw 'Download content is missing.' }
        if ($state.WrongHash) { return '0000000000000000000000000000000000000000000000000000000000000000' }
        return $state.ExpectedHash.ToUpperInvariant()
    }.GetNewClosure()
    $expand = {
        param([string] $File, [string] $Destination)
        $state.Extracted.Add([System.IO.Path]::GetFileName($File))
        $rootDir = Join-Path $Destination 'nsis-3.12'
        $includeDir = Join-Path $rootDir 'Include'
        $null = [System.IO.Directory]::CreateDirectory($includeDir)
        [System.IO.File]::WriteAllText((Join-Path $rootDir 'makensis.exe'), 'new-makensis')
        [System.IO.File]::WriteAllText((Join-Path $includeDir 'MUI2.nsh'), 'mui2')
    }.GetNewClosure()
    $install = {
        param([string] $Package)
        $state.Installed.Add($Package)
        if ($state.InstallFails -or $state.Installed.Count -le $state.InstallFailures) { throw 'choco broke' }
    }.GetNewClosure()
    $installArgs = @{
        Version           = $Version
        Exe               = $exe
        GetVersion        = $getVersion
        Install           = $install
        PathFile          = $pathFile
        Attempts          = $Attempts
        RetryDelaySeconds = $RetryDelaySeconds
        TempDir           = $workTemp
        Download          = $download
        GetHash           = $getHash
        ExpandArchive     = $expand
    }
    $isSuccess = $true
    $text = ''
    try {
        try { $text = (& $script:installer @installArgs *>&1) -join "`n" }
        catch [System.Exception] { $isSuccess = $false; $text = "$_" }
        $path = if (Test-Path -LiteralPath $pathFile) { [System.IO.File]::ReadAllText($pathFile).Trim() } else { '' }
        $hasMakensis = Test-Path -LiteralPath $exe -PathType Leaf
        $makensisText = if ($hasMakensis) { [System.IO.File]::ReadAllText($exe) } else { '' }
        $muiFile = Join-Path (Join-Path $nsisDir 'Include') 'MUI2.nsh'
        $hasMui = Test-Path -LiteralPath $muiFile -PathType Leaf
        $hasStale = Test-Path -LiteralPath (Join-Path $nsisDir 'stale.txt') -PathType Leaf
        [string[]] $siblings = @()
        if (Test-Path -LiteralPath $installRoot) {
            $siblings = @(Get-ChildItem -LiteralPath $installRoot | Select-Object -ExpandProperty Name)
        }
        [string[]] $leftoverSiblings = @($siblings | Where-Object { $_ -ne 'NSIS' })
        [string[]] $leftoverTemp = @()
        if (Test-Path -LiteralPath $workTemp) {
            $leftoverTemp = @(Get-ChildItem -LiteralPath $workTemp | Select-Object -ExpandProperty Name)
        }
        return @{
            IsSuccess        = $isSuccess
            Text             = $text
            State            = $state
            Path             = $path
            ExpectedPath     = $nsisDir
            HasMakensis      = $hasMakensis
            MakensisText     = $makensisText
            HasMui           = $hasMui
            HasStale         = $hasStale
            LeftoverSiblings = $leftoverSiblings
            LeftoverTemp     = $leftoverTemp
        }
    } finally {
        $full = [System.IO.Path]::GetFullPath($temp)
        if (-not $full.StartsWith([System.IO.Path]::GetTempPath(), [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove '$full' outside the temp directory."
        }
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}

function Assert-Install {
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [string] $Name,
        [hashtable] $Result,
        [bool] $IsSuccess,
        [int] $Downloads = 0,
        [int] $Hashes = 0,
        [int] $Extracted = 0,
        [string[]] $Installed = @(),
        [string] $Contains = '',
        [string] $AlsoContains = '',
        [bool] $ExpectArchiveFiles = $false
    )
    $state = $Result.State
    $problem = $null
    if ($Result.IsSuccess -ne $IsSuccess) {
        $problem = "ok was $($Result.IsSuccess)"
    } elseif ($state.Downloads.Count -ne $Downloads) {
        $problem = "downloads: $($state.Downloads.Count)"
    } elseif ($state.Hashes.Count -ne $Hashes) {
        $problem = "hashes: $($state.Hashes.Count)"
    } elseif ($state.Extracted.Count -ne $Extracted) {
        $problem = "extracted: $($state.Extracted.Count)"
    } elseif (($state.Installed -join ',') -ne ($Installed -join ',')) {
        $problem = "installed '$($state.Installed -join ',')'"
    } elseif ($Contains -and -not $Result.Text.Contains($Contains)) {
        $problem = "missing '$Contains'"
    } elseif ($AlsoContains -and -not $Result.Text.Contains($AlsoContains)) {
        $problem = "missing '$AlsoContains'"
    } elseif ($IsSuccess -and $Result.Path -ne $Result.ExpectedPath) {
        $problem = "PATH got '$($Result.Path)'"
    } elseif (-not $IsSuccess -and $Result.Path) {
        $problem = 'a failed install changed PATH'
    } elseif ($Result.LeftoverSiblings.Count -ne 0) {
        $problem = "leftover install dirs: $($Result.LeftoverSiblings -join ',')"
    } elseif ($Result.LeftoverTemp.Count -ne 0) {
        $problem = "leftover temp dirs: $($Result.LeftoverTemp -join ',')"
    } elseif ($ExpectArchiveFiles -and (-not $Result.HasMakensis -or $Result.MakensisText -ne 'new-makensis')) {
        $problem = "makensis.exe content was '$($Result.MakensisText)'"
    } elseif ($ExpectArchiveFiles -and -not $Result.HasMui) {
        $problem = 'missing Include/MUI2.nsh'
    } elseif ($ExpectArchiveFiles -and $Result.HasStale) {
        $problem = 'stale file remained after upgrade'
    }
    if ($problem) {
        Write-Host "FAIL  ${Name}: $problem"
        Write-Host "        $($Result.Text)"
        $script:failures++
        return
    }
    Write-Host "ok    $Name"
}

$script:installer = Join-Path $PSScriptRoot 'Install-Nsis.ps1'
$script:failures = 0

$result = Invoke-Install -Versions @('v3.12')
$check = @{
    Name      = 'the right version skips download and install'
    Result    = $result
    IsSuccess = $true
    Contains  = 'already installed'
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.12')
$check = @{
    Name               = 'fresh pinned install downloads, verifies, extracts, and adds PATH'
    Result             = $result
    IsSuccess          = $true
    Downloads          = 1
    Hashes             = 1
    Extracted          = 1
    Contains           = 'Found nothing'
    ExpectArchiveFiles = $true
}
Assert-Install @check

$result = Invoke-Install -Versions @('v3.10', 'v3.12') -SeedOldInstall $true
$check = @{
    Name               = 'upgrading an older version replaces old files cleanly'
    Result             = $result
    IsSuccess          = $true
    Downloads          = 1
    Hashes             = 1
    Extracted          = 1
    Contains           = 'Found v3.10'
    ExpectArchiveFiles = $true
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.12') -DownloadFailures 1
$check = @{
    Name               = 'a transient download failure retries and succeeds'
    Result             = $result
    IsSuccess          = $true
    Downloads          = 2
    Hashes             = 1
    Extracted          = 1
    Contains           = 'Download attempt 1 of 3 failed: download broke 1. Retrying in 0 seconds.'
    ExpectArchiveFiles = $true
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.12') -DownloadFailures 2
$check = @{
    Name               = 'a download succeeds on the last attempt'
    Result             = $result
    IsSuccess          = $true
    Downloads          = 3
    Hashes             = 1
    Extracted          = 1
    Contains           = 'Download attempt 2 of 3 failed: download broke 2. Retrying in 0 seconds.'
    ExpectArchiveFiles = $true
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.12') -WrongHash $true
$check = @{
    Name         = 'a SHA-256 mismatch retries and falls back to Chocolatey'
    Result       = $result
    IsSuccess    = $true
    Downloads    = 3
    Hashes       = 3
    Installed    = @('3.12.0')
    Contains     = "SHA-256 mismatch for 'nsis-3.12.zip'"
    AlsoContains = 'Falling back to Chocolatey.'
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.12') -DownloadFails $true
$check = @{
    Name      = 'all direct download failures fall back to Chocolatey'
    Result    = $result
    IsSuccess = $true
    Downloads = 3
    Installed = @('3.12.0')
    Contains  = 'Direct NSIS download failed: download broke 3. Falling back to Chocolatey.'
}
Assert-Install @check

$result = Invoke-Install -Versions @('', '') -DownloadFails $true -InstallFails $true
$check = @{
    Name      = 'both direct download and Chocolatey failing fails without changing PATH'
    Result    = $result
    IsSuccess = $false
    Downloads = 3
    Installed = @('3.12.0', '3.12.0', '3.12.0')
    Contains  = 'choco broke'
}
Assert-Install @check

$result = Invoke-Install -Versions @('') -DownloadFails $true -InstallFails $true -Attempts 1
$check = @{
    Name      = 'one attempt fails without retrying'
    Result    = $result
    IsSuccess = $false
    Downloads = 1
    Installed = @('3.12.0')
    Contains  = 'choco broke'
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.11') -Version '3.11'
$check = @{
    Name      = 'an unpinned version skips direct download and uses Chocolatey'
    Result    = $result
    IsSuccess = $true
    Installed = @('3.11.0')
    Contains  = 'Found nothing'
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.11') -Version '3.11' -InstallFailures 1
$check = @{
    Name      = 'an unpinned version retries Chocolatey and succeeds'
    Result    = $result
    IsSuccess = $true
    Installed = @('3.11.0', '3.11.0')
    Contains  = 'Install attempt 1 of 3 failed: choco broke. Retrying in 0 seconds.'
}
Assert-Install @check

$result = Invoke-Install -Versions @('', 'v3.11')
$check = @{
    Name      = 'the wrong version after installing fails'
    Result    = $result
    IsSuccess = $false
    Downloads = 1
    Hashes    = 1
    Extracted = 1
    Contains  = "found 'v3.11'"
}
Assert-Install @check

$result = Invoke-Install -Versions @() -Version '3.12.0'
$check = @{
    Name      = 'a malformed version is rejected'
    Result    = $result
    IsSuccess = $false
    Contains  = 'must look like 3.12'
}
Assert-Install @check

$result = Invoke-Install -Versions @() -Attempts 0
$check = @{
    Name      = 'zero attempts is rejected'
    Result    = $result
    IsSuccess = $false
    Contains  = 'Attempts must be at least 1'
}
Assert-Install @check

$result = Invoke-Install -Versions @() -RetryDelaySeconds -1
$check = @{
    Name      = 'a negative retry delay is rejected'
    Result    = $result
    IsSuccess = $false
    Contains  = 'RetryDelaySeconds must be at least 0'
}
Assert-Install @check

if ($script:failures -gt 0) { Write-Host "`n$($script:failures) check(s) failed."; exit 1 }
Write-Host "`nAll checks passed."
exit 0
