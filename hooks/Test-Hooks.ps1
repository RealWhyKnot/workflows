#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Invoke-Git {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string[]] $Arguments)
    $out = & git @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') failed: $out" }
    $out | Where-Object { $_ -is [string] }
}

function Assert {
    [CmdletBinding()]
    [OutputType([void])]
    param([string] $Name, [bool] $Condition, [string] $Detail = '')
    if ($Condition) { Write-Host "ok    $Name" }
    else { Write-Host "FAIL  $Name$(if ($Detail) { " -- $Detail" })"; $script:failures++ }
}

function Resolve-Bash {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    if ($env:OS -ne 'Windows_NT') {
        $source = Get-Command bash -CommandType Application -ErrorAction SilentlyContinue |
            Where-Object { $_.Source } |
            Select-Object -First 1 -ExpandProperty Source
        if ($source) { return [string]$source }
        return ''
    }
    $candidates = [System.Collections.Generic.List[string]]::new()
    foreach ($gitCommand in @(Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) {
        if (-not $gitCommand.Source) { continue }
        $gitDir = Split-Path -Parent $gitCommand.Source
        $gitDirName = Split-Path -Leaf $gitDir
        $gitRoot = $gitDir
        if ($gitDirName -in @('cmd', 'bin')) {
            $parentDir = Split-Path -Parent $gitDir
            if ($parentDir -and (Split-Path -Leaf $parentDir) -in @('mingw64', 'mingw32', 'usr')) {
                $gitRoot = Split-Path -Parent $parentDir
            } else {
                $gitRoot = $parentDir
            }
        }
        if ($gitRoot) {
            $candidates.Add((Join-Path $gitRoot 'bin\bash.exe'))
            $candidates.Add((Join-Path $gitRoot 'usr\bin\bash.exe'))
        }
    }
    foreach ($programFiles in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($programFiles) {
            $candidates.Add((Join-Path $programFiles 'Git\bin\bash.exe'))
            $candidates.Add((Join-Path $programFiles 'Git\usr\bin\bash.exe'))
        }
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return [string]$candidate
        }
    }
    $bashCommands = @(Get-Command bash -All -CommandType Application -ErrorAction SilentlyContinue)
    foreach ($command in $bashCommands) {
        $source = $command.Source
        if (-not $source) { continue }
        if ($source -match '(?i)\\(WindowsApps|System32)\\bash\.exe$') { continue }
        if (Test-Path -LiteralPath $source -PathType Leaf) {
            return [string]$source
        }
    }
    return ''
}

function Invoke-Hook {
    [CmdletBinding()]
    [OutputType([int])]
    param([string] $Subject, [string] $Config = '')
    $messageFile = Join-Path $script:sandbox 'msg.txt'
    [System.IO.File]::WriteAllText($messageFile, "$Subject`n", (New-Object System.Text.UTF8Encoding($false)))
    $configFile = Join-Path $script:sandbox 'hook-config'
    if ($Config) {
        [System.IO.File]::WriteAllText($configFile, "$Config`n", (New-Object System.Text.UTF8Encoding($false)))
    } elseif (Test-Path -LiteralPath $configFile) {
        Remove-Item -LiteralPath $configFile -Force
    }
    Copy-Item -LiteralPath (Join-Path $script:hooksDir 'commit-msg') (Join-Path $script:sandbox 'commit-msg') -Force
    $null = & $script:bash (Join-Path $script:sandbox 'commit-msg') $messageFile 2>&1
    return $LASTEXITCODE
}

function Invoke-PrepareHook {
    [CmdletBinding()]
    [OutputType([int])]
    param([string] $Message, [string] $Source = '')
    $clock = 'date() { printf "%s\n" "2026.9.8"; }; export -f date; exec "$BASH" "$@"'
    $null = & $script:bash -c $clock -- '.githooks/prepare-commit-msg' $Message $Source 2>&1
    return $LASTEXITCODE
}

$script:failures = 0
$script:hooksDir = $PSScriptRoot
$actionYml = Join-Path (Split-Path -Parent $PSScriptRoot) 'commit-subjects/action.yml'
$script:bash = Resolve-Bash
Assert -Name 'Resolve-Bash returns a single string path' -Condition (
    ($script:bash -is [string]) -and
    ((-not $script:bash) -or (
        (Test-Path -LiteralPath $script:bash -PathType Leaf) -and
        ($script:bash -notmatch '\s/bin/bash')))) -Detail "got '$($script:bash -join ', ')'"

foreach ($file in @('commit-msg', 'prepare-commit-msg')) {
    $path = Join-Path $script:hooksDir $file
    Assert -Name "$file exists" -Condition (Test-Path -LiteralPath $path)
    $text = [System.IO.File]::ReadAllText($path)
    Assert -Name "$file has a bash shebang" -Condition ($text.StartsWith('#!/usr/bin/env bash'))
    Assert -Name "$file uses LF endings" -Condition (-not $text.Contains("`r"))
    Assert -Name "$file reads hook-config" -Condition ($text -match 'hook-config')
}

$hookText = [System.IO.File]::ReadAllText((Join-Path $script:hooksDir 'commit-msg'))
$hookPattern = if ($hookText -match "(?m)^STAMP_PATTERN='([^']+)'") { $Matches[1] } else { $null }
Assert -Name 'commit-msg declares a default stamp pattern' -Condition ($null -ne $hookPattern)

$prepText = [System.IO.File]::ReadAllText((Join-Path $script:hooksDir 'prepare-commit-msg'))
$prepPattern = if ($prepText -match "(?m)^STAMP_PATTERN='([^']+)'") { $Matches[1] } else { $null }
Assert -Name 'both hooks default to the same stamp pattern' -Condition ($hookPattern -eq $prepPattern) -Detail (
    "'$hookPattern' vs '$prepPattern'")

$actionText = [System.IO.File]::ReadAllText($actionYml)
$actionPattern = "stamp-pattern:\s*\r?\n\s*description:[^\r\n]*\r?\n\s*required: false\r?\n\s*default: '([^']+)'"
if ($actionText -match $actionPattern) {
    Assert -Name 'the hooks and the commit-subjects action share one stamp pattern' -Condition (
        $Matches[1] -eq $hookPattern) -Detail "action '$($Matches[1])' vs hook '$hookPattern'"
} else {
    Assert -Name 'the commit-subjects action declares a default stamp pattern' -Condition $false
}

if ($script:bash) {
    $script:sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('hooks-' + [System.Guid]::NewGuid().ToString('N'))
    $sandbox = $script:sandbox
    $null = New-Item -ItemType Directory -Path $sandbox -Force
    try {
        $twoStamps = 'fix: it (2026.9.8.1-A1B2) (2026.9.8.2-C3D4)'
        $conventional = 'CHECK_CONVENTIONAL=1'
        Assert -Name 'one stamp passes' -Condition ((Invoke-Hook -Subject 'feat: a thing (2026.9.8.1-A1B2)') -eq 0)
        Assert -Name 'two stamps fail' -Condition ((Invoke-Hook -Subject $twoStamps) -ne 0)
        Assert -Name 'a plain subject passes by default' -Condition ((Invoke-Hook -Subject 'made changes') -eq 0)
        Assert -Name 'CHECK_CONVENTIONAL rejects a plain subject' -Condition (
            (Invoke-Hook -Subject 'made changes' -Config $conventional) -ne 0)
        Assert -Name 'CHECK_CONVENTIONAL accepts a conventional subject' -Condition (
            (Invoke-Hook -Subject 'feat: a thing' -Config $conventional) -eq 0)
        Assert -Name 'CHECK_CONVENTIONAL accepts a revert subject' -Condition (
            (Invoke-Hook -Subject 'revert: a thing' -Config $conventional) -eq 0)
        Assert -Name 'CHECK_CONVENTIONAL skips a merge subject' -Condition (
            (Invoke-Hook -Subject 'Merge branch x' -Config $conventional) -eq 0)
        Assert -Name 'CHECK_CONVENTIONAL skips a fixup subject' -Condition (
            (Invoke-Hook -Subject 'fixup! feat: a thing' -Config $conventional) -eq 0)
        Assert -Name 'CHECK_CONVENTIONAL skips a squash subject' -Condition (
            (Invoke-Hook -Subject 'squash! feat: a thing' -Config $conventional) -eq 0)
        Assert -Name 'CHECK_STAMP=0 ignores two stamps' -Condition (
            (Invoke-Hook -Subject $twoStamps -Config 'CHECK_STAMP=0') -eq 0)
        Assert -Name 'FORBIDDEN_BODY_PATTERN rejects an issue reference' -Condition (
            (Invoke-Hook -Subject 'docs: tidy #412' -Config "FORBIDDEN_BODY_PATTERN='#[0-9]+'") -ne 0)
        $narrowed = "STAMP_PATTERN='\(2026\.[0-9]+\.[0-9]+\.[0-9]+-[A-F0-9]{4}\)'"
        Assert -Name 'a narrowed STAMP_PATTERN ignores a beta stamp' -Condition (
            (Invoke-Hook -Subject 'fix: it (2026.9.8.1-beta) (2026.9.8.2-beta)' -Config $narrowed) -eq 0)
        $forms = @(
            "CHECK_STAMP=0`nCHECK_CONVENTIONAL=1"
            "CHECK_STAMP='0'`nCHECK_CONVENTIONAL='1'"
            'CHECK_STAMP="0"' + "`n" + 'CHECK_CONVENTIONAL="1"'
            "  CHECK_STAMP=0`n  CHECK_CONVENTIONAL=1`n"
        )
        foreach ($config in $forms) {
            Assert -Name 'combined numeric settings accept two conventional stamps' -Condition (
                (Invoke-Hook -Subject $twoStamps -Config $config) -eq 0)
            Assert -Name 'combined numeric settings still reject a plain subject' -Condition (
                (Invoke-Hook -Subject 'made changes' -Config $config) -ne 0)
        }
        Assert -Name 'a custom conventional pattern is used' -Condition (
            (Invoke-Hook -Subject 'ship: release' -Config "CHECK_CONVENTIONAL=1`nCONVENTIONAL_PATTERN='^ship: '") -eq 0)
        Assert -Name 'a custom conventional pattern rejects the default' -Condition (
            (Invoke-Hook -Subject 'feat: release' -Config "CHECK_CONVENTIONAL=1`nCONVENTIONAL_PATTERN='^ship: '") -ne 0)
        Assert -Name 'an en dash in the subject fails' -Condition (
            (Invoke-Hook -Subject "fix: pages 1$([char]0x2013)3") -ne 0)
        Assert -Name 'an em dash in the subject fails' -Condition (
            (Invoke-Hook -Subject "fix: fast $([char]0x2014) and small") -ne 0)
        Assert -Name 'a hyphen in the subject passes' -Condition (
            (Invoke-Hook -Subject 'fix: pages 1-3, fast and small') -eq 0)
        $repo = Join-Path $sandbox 'repo'
        $null = New-Item -ItemType Directory -Path $repo -Force
        Push-Location -LiteralPath $repo
        try {
            $null = Invoke-Git @('init', '--initial-branch=main', '--quiet')
            $null = Invoke-Git @('config', 'user.name', 'Test')
            $null = Invoke-Git @('config', 'user.email', 'test@example.com')
            $null = New-Item -ItemType Directory -Path (Join-Path $repo '.githooks') -Force
            $prepareSource = Join-Path $script:hooksDir 'prepare-commit-msg'
            Copy-Item -LiteralPath $prepareSource (Join-Path $repo '.githooks/prepare-commit-msg') -Force

            $today = '2026.9.8'
            $stamp = "$today.42-ABCD"

            $gitPath = (& git rev-parse --git-path 'commit-version.txt').Trim()
            if ($LASTEXITCODE -ne 0) { throw 'Could not resolve the test version file.' }
            $private = if ([System.IO.Path]::IsPathRooted($gitPath)) { $gitPath } else { Join-Path $repo $gitPath }
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $private) -Force
            [System.IO.File]::WriteAllText($private, $stamp)
            [System.IO.File]::WriteAllText(
                (Join-Path $repo '.githooks/hook-config'),
                "VERSION_FILE='commit-version.txt'`nVERSION_IN_GITDIR=1`nCHECK_CONVENTIONAL=1`n")

            $messageFile = Join-Path $repo 'msg.txt'
            [System.IO.File]::WriteAllText($messageFile, "docs: sample`n")
            $prepareExit = Invoke-PrepareHook -Message $messageFile
            Assert -Name 'prepare accepts the existing quoted version-file config' -Condition ($prepareExit -eq 0)
            $subject = ([System.IO.File]::ReadAllText($messageFile) -split "`n")[0].Trim()

            Assert -Name 'the git-dir version file supplies the stamp' -Condition (
                $subject -eq "docs: sample ($stamp)") -Detail "got '$subject'"
            $rootVersion = Join-Path $repo 'version.txt'
            Assert -Name 'no root version.txt is created' -Condition (-not (Test-Path -LiteralPath $rootVersion))
            Assert -Name 'the private version file survives' -Condition (Test-Path -LiteralPath $private)

            $null = Invoke-Git @('commit', '--allow-empty', '--quiet', '-m', 'base')
            $prefix = (Invoke-Git @('rev-parse', 'HEAD')).Trim().Substring(0, 4)
            $sha1 = [System.Security.Cryptography.SHA1]::Create()
            $candidateNumber = 0
            do {
                $candidateNumber++
                $body = [System.Text.Encoding]::ASCII.GetBytes("$candidateNumber")
                $header = [System.Text.Encoding]::ASCII.GetBytes("blob $($body.Length)`0")
                $digest = $sha1.ComputeHash([byte[]]($header + $body))
                $hash = [System.BitConverter]::ToString($digest).Replace('-', '').ToLowerInvariant()
            } until ($hash.StartsWith($prefix))
            $twin = Join-Path $sandbox 'twin.txt'
            [System.IO.File]::WriteAllText($twin, "$candidateNumber")
            $null = Invoke-Git @('hash-object', '-w', $twin)
            Remove-Item -LiteralPath $private -Force
            [System.IO.File]::WriteAllText($messageFile, "docs: fresh day`n")
            $prepareExit = Invoke-PrepareHook -Message $messageFile
            Assert -Name 'prepare creates a new version successfully' -Condition ($prepareExit -eq 0)
            $subject = ([System.IO.File]::ReadAllText($messageFile) -split "`n")[0].Trim()
            $head = (Invoke-Git @('rev-parse', 'HEAD')).Trim().Substring(0, 4).ToUpperInvariant()
            Assert -Name 'a new day stamps exactly four hex digits of HEAD' -Condition (
                $subject -eq "docs: fresh day ($today.0-$head)") -Detail "got '$subject'"
            Assert -Name 'the new stamp matches the default pattern' -Condition (
                $subject -match $prepPattern) -Detail "got '$subject'"

            [System.IO.File]::WriteAllText($messageFile, "docs: typed ($stamp)`n")
            $prepareExit = Invoke-PrepareHook -Message $messageFile -Source 'message'
            Assert -Name 'prepare rejects a typed stamp outside a rebase' -Condition ($prepareExit -ne 0)

            $hookPath = Join-Path $repo '.githooks/prepare-commit-msg'
            if ($env:OS -ne 'Windows_NT') {
                $null = & chmod +x $hookPath
                if ($LASTEXITCODE -ne 0) { throw "chmod failed on $hookPath" }
            }
            $null = Invoke-Git @('config', 'core.hooksPath', '.githooks')
            $null = Invoke-Git @('switch', '--quiet', '--create', 'side')
            [System.IO.File]::WriteAllText((Join-Path $repo 'side.txt'), "side`n")
            $null = Invoke-Git @('add', '--', 'side.txt')
            $null = Invoke-Git @('commit', '--quiet', '-m', 'feat: side')
            $sideSubject = (Invoke-Git @('log', '-1', '--format=%s')).Trim()
            Assert -Name 'a hooked commit gets a stamp' -Condition ($sideSubject -match $prepPattern) -Detail (
                "got '$sideSubject'")
            $null = Invoke-Git @('switch', '--quiet', 'main')
            [System.IO.File]::WriteAllText((Join-Path $repo 'main.txt'), "main`n")
            $null = Invoke-Git @('add', '--', 'main.txt')
            $null = Invoke-Git @('commit', '--quiet', '-m', 'feat: main')
            $null = & git rebase --quiet main side 2>&1
            $rebaseExit = $LASTEXITCODE
            if ($rebaseExit -ne 0) { $null = Invoke-Git @('rebase', '--abort') }
            $rebased = (Invoke-Git @('log', '-1', '--format=%s', 'side')).Trim()
            Assert -Name 'a rebase keeps a stamped subject' -Condition (
                $rebaseExit -eq 0 -and $rebased -eq $sideSubject) -Detail "exit $rebaseExit, got '$rebased'"
            $null = Invoke-Git @('switch', '--quiet', 'main')
            $null = & git cherry-pick side 2>&1
            $pickExit = $LASTEXITCODE
            if ($pickExit -ne 0) { $null = Invoke-Git @('cherry-pick', '--abort') }
            $picked = (Invoke-Git @('log', '-1', '--format=%s')).Trim()
            Assert -Name 'a cherry-pick keeps a stamped subject' -Condition (
                $pickExit -eq 0 -and $picked -eq $sideSubject) -Detail "exit $pickExit, got '$picked'"
        } finally { Pop-Location }
    } finally { Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue }
} else {
    Write-Host 'skip  bash not available, hook behaviour not exercised'
}

Assert -Name 'the installer exists' -Condition (Test-Path -LiteralPath (Join-Path $script:hooksDir 'Install-Hooks.ps1'))

$installRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('install-hooks-' + [System.Guid]::NewGuid().ToString('N'))
try {
    $null = New-Item -ItemType Directory -Path $installRoot -Force
    $null = Invoke-Git @('-C', $installRoot, 'init', '--quiet')
    $installer = Join-Path $script:hooksDir 'Install-Hooks.ps1'
    $installed = Join-Path $installRoot '.githooks'
    $shippedCommit = [System.IO.File]::ReadAllText((Join-Path $script:hooksDir 'commit-msg')) -replace "`r`n", "`n"
    $shippedPrep = (
        [System.IO.File]::ReadAllText((Join-Path $script:hooksDir 'prepare-commit-msg')) -replace "`r`n", "`n"
    )
    $shippedPush = [System.IO.File]::ReadAllText((Join-Path $script:hooksDir 'pre-push')) -replace "`r`n", "`n"

    $null = & $installer -RepoRoot $installRoot *>&1
    $hooksPath = (Invoke-Git @('-C', $installRoot, 'config', '--get', 'core.hooksPath')).Trim()
    Assert -Name 'fresh install copies commit-msg and prepare-commit-msg and sets core.hooksPath' -Condition (
        (Test-Path -LiteralPath (Join-Path $installed 'commit-msg') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $installed 'prepare-commit-msg') -PathType Leaf) -and
        -not (Test-Path -LiteralPath (Join-Path $installed 'pre-push') -PathType Leaf) -and
        $hooksPath -ceq '.githooks')

    $null = & $installer -RepoRoot $installRoot -NoStamp -CheckConventional *>&1
    $configFile = Join-Path $installed 'hook-config'
    Assert -Name 'explicit config flags write hook-config' -Condition (
        (Test-Path -LiteralPath $configFile -PathType Leaf) -and
        ([System.IO.File]::ReadAllText($configFile) -ceq "CHECK_STAMP=0`nCHECK_CONVENTIONAL=1`n"))

    Remove-Item -LiteralPath (Join-Path $installed 'prepare-commit-msg') -Force
    [System.IO.File]::WriteAllText((Join-Path $installed 'commit-msg'), "#!/usr/bin/env bash`necho stale`n")
    $null = & $installer -RepoRoot $installRoot -Force *>&1
    Assert -Name '-Force without config flags preserves hook-config and refreshes commit-msg' -Condition (
        ([System.IO.File]::ReadAllText($configFile) -ceq "CHECK_STAMP=0`nCHECK_CONVENTIONAL=1`n") -and
        ([System.IO.File]::ReadAllText((Join-Path $installed 'commit-msg')) -ceq $shippedCommit) -and
        -not (Test-Path -LiteralPath (Join-Path $installed 'prepare-commit-msg') -PathType Leaf))

    $customPush = "#!/usr/bin/env bash`necho custom`n"
    [System.IO.File]::WriteAllText((Join-Path $installed 'pre-push'), $customPush)
    [System.IO.File]::WriteAllText((Join-Path $installed 'commit-msg'), "#!/usr/bin/env bash`necho old`n")
    $null = Invoke-Git @('-C', $installRoot, 'config', '--unset', 'core.hooksPath')
    $null = & $installer -RepoRoot $installRoot -Refresh *>&1
    $hooksPath = (Invoke-Git @('-C', $installRoot, 'config', '--get', 'core.hooksPath')).Trim()
    Assert -Name '-Refresh updates present hooks, keeps hook-config and custom pre-push' -Condition (
        ([System.IO.File]::ReadAllText((Join-Path $installed 'commit-msg')) -ceq $shippedCommit) -and
        -not (Test-Path -LiteralPath (Join-Path $installed 'prepare-commit-msg') -PathType Leaf) -and
        ([System.IO.File]::ReadAllText((Join-Path $installed 'pre-push')) -ceq $customPush) -and
        ([System.IO.File]::ReadAllText($configFile) -ceq "CHECK_STAMP=0`nCHECK_CONVENTIONAL=1`n") -and
        $hooksPath -ceq '.githooks')

    [System.IO.File]::WriteAllText((Join-Path $installed 'prepare-commit-msg'), "#!/usr/bin/env bash`necho old prep`n")
    $null = & $installer -RepoRoot $installRoot -Refresh *>&1
    Assert -Name '-Refresh updates prepare-commit-msg when already present' -Condition (
        [System.IO.File]::ReadAllText((Join-Path $installed 'prepare-commit-msg')) -ceq $shippedPrep)

    $null = & $installer -RepoRoot $installRoot -ForbiddenBodyPattern '#[0-9]+' *>&1
    Assert -Name 'explicit config flags update existing hook-config' -Condition (
        [System.IO.File]::ReadAllText($configFile) -ceq "FORBIDDEN_BODY_PATTERN='#[0-9]+'`n")

    $null = & $installer -RepoRoot $installRoot -Refresh -PrePush *>&1
    Assert -Name '-Refresh with -PrePush replaces pre-push and keeps hook-config' -Condition (
        ([System.IO.File]::ReadAllText((Join-Path $installed 'pre-push')) -ceq $shippedPush) -and
        ([System.IO.File]::ReadAllText($configFile) -ceq "FORBIDDEN_BODY_PATTERN='#[0-9]+'`n"))

    $noPushRoot = Join-Path $installRoot 'no-push'
    $null = New-Item -ItemType Directory -Path $noPushRoot -Force
    $null = Invoke-Git @('-C', $noPushRoot, 'init', '--quiet')
    $null = & $installer -RepoRoot $noPushRoot -NoStamp *>&1
    $noPushHooks = Join-Path $noPushRoot '.githooks'
    Assert -Name 'pre-push is left out by default' -Condition (
        -not (Test-Path -LiteralPath (Join-Path $noPushHooks 'pre-push') -PathType Leaf))
    $null = & $installer -RepoRoot $noPushRoot -NoStamp -PrePush *>&1
    $copied = Join-Path $noPushHooks 'pre-push'
    Assert -Name '-PrePush installs the shared pre-push' -Condition (
        (Test-Path -LiteralPath $copied -PathType Leaf) -and
        [System.IO.File]::ReadAllText($copied) -ceq $shippedPush)

    $null = & $installer -RepoRoot $noPushRoot -ResetConfig *>&1
    Assert -Name '-ResetConfig removes hook-config and restores prepare-commit-msg' -Condition (
        -not (Test-Path -LiteralPath (Join-Path $noPushHooks 'hook-config') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $noPushHooks 'prepare-commit-msg') -PathType Leaf) -and
        ([System.IO.File]::ReadAllText((Join-Path $noPushHooks 'prepare-commit-msg')) -ceq $shippedPrep))

    $emptyRefreshRoot = Join-Path $installRoot 'empty-refresh'
    $null = New-Item -ItemType Directory -Path $emptyRefreshRoot -Force
    $null = Invoke-Git @('-C', $emptyRefreshRoot, 'init', '--quiet')
    $null = & $installer -RepoRoot $emptyRefreshRoot -Refresh *>&1
    $emptyRefreshExit = $LASTEXITCODE
    $null = & git -C $emptyRefreshRoot config --get core.hooksPath 2>&1
    $emptyHooksUnset = $LASTEXITCODE -ne 0
    Assert -Name '-Refresh without .githooks fails and leaves repo untouched' -Condition (
        $emptyRefreshExit -ne 0 -and
        -not (Test-Path -LiteralPath (Join-Path $emptyRefreshRoot '.githooks')) -and
        $emptyHooksUnset)

    $customOnlyRoot = Join-Path $installRoot 'custom-only-refresh'
    $null = New-Item -ItemType Directory -Path $customOnlyRoot -Force
    $null = Invoke-Git @('-C', $customOnlyRoot, 'init', '--quiet')
    $customOnlyHooks = Join-Path $customOnlyRoot '.githooks'
    $null = New-Item -ItemType Directory -Path $customOnlyHooks -Force
    [System.IO.File]::WriteAllText((Join-Path $customOnlyHooks 'pre-push'), $customPush)
    $null = Invoke-Git @('-C', $customOnlyRoot, 'config', 'core.hooksPath', '.custom-hooks')
    $null = & $installer -RepoRoot $customOnlyRoot -Refresh *>&1
    $customRefreshExit = $LASTEXITCODE
    $customHooksPath = (Invoke-Git @('-C', $customOnlyRoot, 'config', '--get', 'core.hooksPath')).Trim()
    Assert -Name '-Refresh with only custom pre-push fails and keeps core.hooksPath' -Condition (
        $customRefreshExit -ne 0 -and
        $customHooksPath -ceq '.custom-hooks' -and
        ([System.IO.File]::ReadAllText((Join-Path $customOnlyHooks 'pre-push')) -ceq $customPush))

    $refusedRefresh = $false
    try {
        $null = & $installer -RepoRoot $installRoot -Refresh -NoStamp *>&1
    } catch [System.Management.Automation.RuntimeException] {
        $refusedRefresh = $true
    }
    Assert -Name '-Refresh with -NoStamp is refused' -Condition $refusedRefresh

    $refusedReset = $false
    try {
        $null = & $installer -RepoRoot $installRoot -ResetConfig -CheckConventional *>&1
    } catch [System.Management.Automation.RuntimeException] {
        $refusedReset = $true
    }
    Assert -Name '-ResetConfig with -CheckConventional is refused' -Condition $refusedReset

    $laneRoot = Join-Path $installRoot 'with-lane'
    $null = New-Item -ItemType Directory -Path (Join-Path $laneRoot '.github/lint') -Force
    $null = Invoke-Git @('-C', $laneRoot, 'init', '--quiet')
    [System.IO.File]::WriteAllText((Join-Path $laneRoot '.github/lint/pre-push-lane'), "#!/usr/bin/env bash`n")
    $null = & $installer -RepoRoot $laneRoot *>&1
    $laneHooks = Join-Path $laneRoot '.githooks'
    Assert -Name 'pre-push is installed by default when pre-push-lane exists' -Condition (
        (Test-Path -LiteralPath (Join-Path $laneHooks 'pre-push') -PathType Leaf) -and
        ([System.IO.File]::ReadAllText((Join-Path $laneHooks 'pre-push')) -ceq $shippedPush))

    $optOutRoot = Join-Path $installRoot 'opt-out-lane'
    $null = New-Item -ItemType Directory -Path (Join-Path $optOutRoot '.github/lint') -Force
    $null = Invoke-Git @('-C', $optOutRoot, 'init', '--quiet')
    [System.IO.File]::WriteAllText((Join-Path $optOutRoot '.github/lint/pre-push-lane'), "#!/usr/bin/env bash`n")
    $null = & $installer -RepoRoot $optOutRoot -NoPrePush *>&1
    Assert -Name '-NoPrePush skips pre-push even when pre-push-lane exists' -Condition (
        -not (Test-Path -LiteralPath (Join-Path $optOutRoot '.githooks/pre-push') -PathType Leaf))

    $refusedPrePush = $false
    try {
        $null = & $installer -RepoRoot $laneRoot -PrePush -NoPrePush *>&1
    } catch [System.Management.Automation.RuntimeException] {
        $refusedPrePush = $true
    }
    Assert -Name '-PrePush with -NoPrePush is refused' -Condition $refusedPrePush
} finally {
    Remove-Item -LiteralPath $installRoot -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:failures -gt 0) { Write-Host "`n$($script:failures) check(s) failed."; exit 1 }
Write-Host "`nAll checks passed."
exit 0
