#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param(
    [string] $Version = '3.12',
    [string] $Exe = 'C:\Program Files (x86)\NSIS\makensis.exe',
    [scriptblock] $GetVersion = $null,
    [scriptblock] $Install = $null,
    [string] $PathFile = $env:GITHUB_PATH,
    [int] $Attempts = 3,
    [int] $RetryDelaySeconds = 30,
    [string] $TempDir = '',
    [scriptblock] $Download = $null,
    [scriptblock] $GetHash = $null,
    [scriptblock] $ExpandArchive = $null
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Get-ParentDirectory {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string] $Path
    )
    $trimmed = $Path.TrimEnd('\', '/')
    $index = $trimmed.LastIndexOfAny([char[]]'\/')
    if ($index -lt 0) { throw "Cannot determine parent directory for '$Path'." }
    if ($index -eq 0) { return $trimmed.Substring(0, 1) }
    if ($index -eq 2 -and $trimmed[1] -eq ':') { return $trimmed.Substring(0, 3) }
    return $trimmed.Substring(0, $index)
}

function Install-DirectoryAtomic {
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string] $SourceDir,
        [Parameter(Mandatory)][string] $TargetDir
    )
    $parentDir = Get-ParentDirectory -Path $TargetDir
    $null = [System.IO.Directory]::CreateDirectory($parentDir)
    $token = [System.Guid]::NewGuid().ToString('N')
    $stagingDir = "$TargetDir.staging-$token"
    $backupDir = "$TargetDir.backup-$token"
    $movedBackup = $false
    $movedTarget = $false
    try {
        Copy-Item -LiteralPath $SourceDir -Destination $stagingDir -Recurse
        if (Test-Path -LiteralPath $TargetDir) {
            [System.IO.Directory]::Move($TargetDir, $backupDir)
            $movedBackup = $true
        }
        [System.IO.Directory]::Move($stagingDir, $TargetDir)
        $movedTarget = $true
    } catch [System.Exception] {
        try {
            if (-not $movedTarget -and $movedBackup -and (Test-Path -LiteralPath $backupDir) -and
                -not (Test-Path -LiteralPath $TargetDir)) {
                [System.IO.Directory]::Move($backupDir, $TargetDir)
            }
        } finally {
            if (Test-Path -LiteralPath $stagingDir) {
                Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        throw
    }
    if ($movedBackup -and (Test-Path -LiteralPath $backupDir)) {
        try {
            Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction Stop
        } catch [System.Exception] {
            Write-Host "Could not remove old NSIS backup '$backupDir': $_"
        }
    }
}

function Install-NsisArchive {
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string] $Version,
        [Parameter(Mandatory)][hashtable] $Release,
        [Parameter(Mandatory)][string] $TargetDir,
        [Parameter(Mandatory)][string] $TempRoot,
        [Parameter(Mandatory)][scriptblock] $Download,
        [Parameter(Mandatory)][scriptblock] $GetHash,
        [Parameter(Mandatory)][scriptblock] $ExpandArchive
    )
    $workDir = Join-Path $TempRoot ('nsis-install-' + [System.Guid]::NewGuid().ToString('N'))
    $null = [System.IO.Directory]::CreateDirectory($workDir)
    try {
        $zipFile = Join-Path $workDir "nsis-$Version.zip"
        & $Download $Release.Uri $zipFile
        $hash = & $GetHash $zipFile
        if ($hash -ne $Release.Hash) {
            throw "SHA-256 mismatch for 'nsis-$Version.zip': expected $($Release.Hash), got '$hash'."
        }
        $extractedDir = Join-Path $workDir 'extracted'
        $null = [System.IO.Directory]::CreateDirectory($extractedDir)
        & $ExpandArchive $zipFile $extractedDir
        $rootDir = Join-Path $extractedDir $Release.Root
        $makensis = Join-Path $rootDir 'makensis.exe'
        if (-not (Test-Path -LiteralPath $makensis -PathType Leaf)) {
            throw "Extracted archive missing '$($Release.Root)/makensis.exe'."
        }
        Install-DirectoryAtomic -SourceDir $rootDir -TargetDir $TargetDir
    } finally {
        if (Test-Path -LiteralPath $workDir) {
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-ChocoInstall {
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string] $Package,
        [Parameter(Mandatory)][scriptblock] $Install,
        [Parameter(Mandatory)][int] $Attempts,
        [Parameter(Mandatory)][int] $RetryDelaySeconds
    )
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            & $Install $Package
            return
        } catch [System.Exception] {
            if ($attempt -eq $Attempts) { throw }
            Write-Host (
                "Install attempt $attempt of $Attempts failed: $_. Retrying in $RetryDelaySeconds seconds.")
            if ($RetryDelaySeconds -gt 0) { Start-Sleep -Seconds $RetryDelaySeconds }
        }
    }
}

if ($Version -notmatch '^\d+\.\d+$') { throw "NSIS version must look like 3.12, got '$Version'." }
if ($Attempts -lt 1) { throw 'Attempts must be at least 1.' }
if ($RetryDelaySeconds -lt 0) { throw 'RetryDelaySeconds must be at least 0.' }
$want = "v$Version"
$exeDir = Get-ParentDirectory -Path $Exe
$tempRoot = if ($TempDir) {
    $TempDir
} elseif ($env:RUNNER_TEMP) {
    $env:RUNNER_TEMP
} else {
    [System.IO.Path]::GetTempPath()
}

$releases = @{
    '3.12' = @{
        Uri  = 'https://downloads.sourceforge.net/project/nsis/NSIS%203/3.12/nsis-3.12.zip'
        Hash = '56581f90db321581c5381193d796fffcf2d24b2f8fed2160a6c6a3baa67f2c4f'
        Root = 'nsis-3.12'
    }
}

if (-not $GetVersion) {
    $GetVersion = {
        param([string] $Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '' }
        $out = & $Path /VERSION
        $global:LASTEXITCODE = 0
        return "$out".Trim()
    }
}
if (-not $Download) {
    $Download = {
        param([string] $Uri, [string] $File)
        Invoke-WebRequest -Uri $Uri -OutFile $File -UserAgent 'curl/8.0.0' -TimeoutSec 60
    }
}
if (-not $GetHash) {
    $GetHash = {
        param([string] $File)
        (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash
    }
}
if (-not $ExpandArchive) {
    $ExpandArchive = {
        param([string] $File, [string] $Destination)
        Expand-Archive -LiteralPath $File -DestinationPath $Destination
    }
}
if (-not $Install) {
    $Install = {
        param([string] $Package)
        & choco install nsis --version $Package --force -y --no-progress
        if ($LASTEXITCODE -ne 0) { throw "choco install nsis $Package failed ($LASTEXITCODE)" }
    }
}

$have = & $GetVersion $Exe
if ($have -eq $want) {
    Write-Host "NSIS $have is already installed."
} else {
    $from = if ($have) { $have } else { 'nothing' }
    Write-Host "Found $from, installing NSIS $want."
    $installedDirect = $false
    if ($releases.ContainsKey($Version)) {
        $archiveArgs = @{
            Version       = $Version
            Release       = $releases[$Version]
            TargetDir     = $exeDir
            TempRoot      = $tempRoot
            Download      = $Download
            GetHash       = $GetHash
            ExpandArchive = $ExpandArchive
        }
        $lastError = ''
        for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
            try {
                Install-NsisArchive @archiveArgs
                $installedDirect = $true
                break
            } catch [System.Exception] {
                $lastError = "$_"
                if ($attempt -lt $Attempts) {
                    Write-Host (
                        "Download attempt $attempt of $Attempts failed: $lastError. " +
                        "Retrying in $RetryDelaySeconds seconds.")
                    if ($RetryDelaySeconds -gt 0) { Start-Sleep -Seconds $RetryDelaySeconds }
                }
            }
        }
        if (-not $installedDirect) {
            Write-Host "Direct NSIS download failed: $lastError. Falling back to Chocolatey."
        }
    }
    if (-not $installedDirect) {
        $chocoArgs = @{
            Package           = "$Version.0"
            Install           = $Install
            Attempts          = $Attempts
            RetryDelaySeconds = $RetryDelaySeconds
        }
        Invoke-ChocoInstall @chocoArgs
    }
    $have = & $GetVersion $Exe
    if ($have -ne $want) { throw "Expected NSIS $want after installing, found '$have'." }
}

if ($PathFile) {
    $pathFileFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PathFile)
    [System.IO.File]::AppendAllText($pathFileFull, $exeDir + [Environment]::NewLine)
}
exit 0
