#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param([string] $Checker = (Join-Path $PSScriptRoot 'csharp/.github/lint/CSharpStyle.cs'))

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$sandbox = Join-Path $temporaryRoot ('csharp-style-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($sandbox)
try {
    $source = Join-Path $sandbox 'CSharpStyle.cs'
    Copy-Item -LiteralPath $Checker -Destination $source
    $binary = Join-Path $sandbox 'bin'
    $build = & dotnet build $source --output $binary 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Could not build the checker: $($build -join "`n")" }
    $assembly = Join-Path $binary 'CSharpStyle.dll'
    $repository = Join-Path $sandbox 'cases'
    $cases = @(
        foreach ($package in @('Microsoft.NET.ILLink.Tasks', 'Microsoft.DotNet.ILCompiler', 'Example.Library')) {
            foreach ($roll in @('disable', 'latestFeature')) {
                @{
                    Package = $package; Roll = $roll; Version = '10.0.203'; Path = 'src/App/packages.lock.json'
                    Tracked = $true; Implicit = $package -ne 'Example.Library'
                }
            }
        }
        foreach ($version in @('10.0', '10.0.203.1', '10.0.203-preview.1', '10.0.x', '10..203', '10.0.', '9.0.203')) {
            @{
                Package = 'Microsoft.NET.ILLink.Tasks'; Roll = 'disable'; Version = $version
                Path = 'packages.lock.json'; Tracked = $true; Implicit = $true
            }
        }
        $excludedPaths = @('vendor/packages.lock.json', 'external/packages.lock.json', 'untracked/packages.lock.json')
        foreach ($path in $excludedPaths) {
            @{
                Package = 'Microsoft.NET.ILLink.Tasks'; Roll = 'latestFeature'; Version = '10.0.203'
                Path = $path; Tracked = $path -ne 'untracked/packages.lock.json'; Implicit = $false
            }
        }
    )
    $index = 0
    $untracked = [System.Collections.Generic.List[string]]::new()
    foreach ($case in $cases) {
        $index++
        $case.Unity = $false
        $case.Root = Join-Path $repository "case-$index"
        $null = [IO.Directory]::CreateDirectory((Join-Path $case.Root '.github/lint'))
        foreach ($file in @('App.slnx', 'Directory.Build.props', '.editorconfig', '.gitattributes')) {
            [IO.File]::WriteAllText((Join-Path $case.Root $file), '')
        }
        [IO.File]::WriteAllText((Join-Path $case.Root '.github/lint/vendored-paths.txt'), "vendor/`n")
        [IO.File]::WriteAllText((Join-Path $case.Root '.github/lint/vendored-paths.local.txt'), "/external/`n")
        $globalJson = @{ sdk = @{ version = $case.Version; rollForward = $case.Roll } } | ConvertTo-Json -Depth 2
        [IO.File]::WriteAllText((Join-Path $case.Root 'global.json'), $globalJson)
        $lockPath = Join-Path $case.Root $case.Path
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $lockPath))
        $dependency = @{ $case.Package = @{ type = 'Direct'; resolved = '10.0.3' } }
        $packages = @{ version = 1; dependencies = @{ 'net10.0' = $dependency } }
        [IO.File]::WriteAllText($lockPath, ($packages | ConvertTo-Json -Depth 5))
        if (-not $case.Tracked) { $untracked.Add(":(exclude)case-$index/$($case.Path)") }
        $expected = ''
        if ($case.Implicit -and ($case.Roll -ne 'disable' -or $case.Version -ne '10.0.203')) {
            $expected = "global.json(1,1): CS-24 packages.lock.json has $($case.Package); " +
            'pin the exact SDK with rollForward disable'
        } elseif (-not $case.Implicit -and $case.Roll -ne 'latestFeature') {
            $expected = 'global.json(1,1): CS-24 pin sdk.version 10.x with rollForward latestFeature'
        }
        $case.Expected = $expected
        $case.ExpectedCode = if ($expected) { 1 } else { 0 }
        $case.Name = "$($case.Package), $($case.Roll), $($case.Version), $($case.Path)"
    }
    $unityCases = @(
        @{
            Name = 'catch variable'; Finding = $true
            Code = 'void Run() { try { Work(); } catch (Exception ex) { Debug.LogError(ex.Message); } }'
        }
        @{
            Name = 'catch inner exception'; Finding = $true
            Code = 'void Run() { try { Work(); } catch (Exception ex) { Debug.LogError(ex.InnerException.Message); } }'
        }
        @{
            Name = 'typed parameter'; Finding = $true
            Code = 'void Run(System.Exception ex) { Debug.LogError(ex.Message); }'
        }
        @{
            Name = 'pattern variable'; Finding = $true
            Code = 'void Run(object value) { if (value is IOException io) { Debug.LogError(io.Message); } }'
        }
        @{
            Name = 'record message'; Finding = $false
            Code = 'void Run(SquishProblem problem) { Debug.LogError(LogPrefix + problem.Message, problem.Context); }'
        }
        @{
            Name = 'log exception'; Finding = $false
            Code = 'void Run(Exception ex, object context) { Debug.LogException(ex, context); }'
        }
        @{
            Name = 'typed local'; Finding = $true
            Code = 'void Run() { IOException io = GetError(); Debug.LogWarning(io.Message); }'
        }
        @{
            Name = 'parameter inner exception'; Finding = $true
            Code = 'void Run(Exception ex) { Debug.LogError(ex.InnerException.Message); }'
        }
        @{
            Name = 'local inner exception'; Finding = $true
            Code = 'void Run() { Exception ex = GetError(); Debug.LogError(ex.InnerException.Message); }'
        }
        @{
            Name = 'pattern inner exception'; Finding = $true
            Code = 'void Run(object value) { if (value is IOException io) Debug.LogError(io.InnerException.Message); }'
        }
        @{
            Name = 'record inner exception'; Finding = $false
            Code = 'void Run(SquishProblem problem) { Debug.LogError(problem.InnerException.Message); }'
        }
        @{
            Name = 'other method parameter'; Finding = $false
            Code = 'void Other(Exception ex) { Work(); } void Run(SquishProblem ex) { Debug.LogError(ex.Message); }'
        }
        @{
            Name = 'other catch scope'; Finding = $false
            Code = 'void Run() { try { Work(); } catch (Exception ex) { Work(); } ' +
            '{ SquishProblem ex = GetProblem(); Debug.LogError(ex.Message); } }'
        }
        @{
            Name = 'inferred local'; Finding = $false
            Code = 'void Run() { var ex = GetProblem(); Debug.LogError(ex.Message); }'
        }
        @{
            Name = 'exception field'; Finding = $false
            Code = 'Exception ex; void Run() { Debug.LogError(ex.Message); }'
        }
        @{
            Name = 'nullable parameter'; Finding = $true
            Code = 'void Run(System.Exception? ex) { if (ex != null) Debug.LogError(ex.Message); }'
        }
        @{
            Name = 'parenthesized exception'; Finding = $true
            Code = 'void Run(Exception ex) { Debug.LogError((ex).Message); }'
        }
        @{
            Name = 'captured exception'; Finding = $true
            Code = 'void Run(Exception ex) { Action log = () => Debug.LogError(ex.Message); }'
        }
    )
    foreach ($case in $unityCases) {
        $index++
        $case.Unity = $true
        $case.Diagnostic = '^Sample\.cs\(1,\d+\): CS-14 log exceptions with Debug\.LogException\(ex, context\)$'
        $case.Root = Join-Path $repository "case-$index"
        $null = [IO.Directory]::CreateDirectory((Join-Path $case.Root '.github/lint'))
        $null = [IO.Directory]::CreateDirectory((Join-Path $case.Root 'ProjectSettings'))
        [IO.File]::WriteAllText((Join-Path $case.Root '.github/lint/vendored-paths.txt'), '')
        [IO.File]::WriteAllText((Join-Path $case.Root 'ProjectSettings/ProjectVersion.txt'), '2022.3.22f1')
        $code = 'record SquishProblem(string Message, object Context); class Sample { ' + $case.Code + ' }'
        [IO.File]::WriteAllText((Join-Path $case.Root 'Sample.cs'), $code)
        $case.ExpectedCode = if ($case.Finding) { 1 } else { 0 }
    }
    $nameCases = @(
        @{
            Name = 'single-letter local var'; Letter = 'x'
            Code = 'class Sample { void Run() { int x = 1; } }'
        }
        @{
            Name = 'single-letter using var'; Letter = 'x'
            Code = 'class Sample { void Run() { using var x = Open(); } }'
        }
        @{
            Name = 'single-letter parameter'; Letter = 'p'
            Code = 'class Sample { void Run(int p) { } }'
        }
        @{
            Name = 'single-letter lambda parameter'; Letter = 'x'
            Code = 'class Sample { void Run() { Func<int, int> fn = x => x + 1; } }'
        }
        @{
            Name = 'single-letter foreach var'; Letter = 'i'
            Code = 'class Sample { void Run(int[] items) { foreach (int i in items) { } } }'
        }
        @{
            Name = 'single-letter catch var'; Letter = 'e'
            Code = 'class Sample { void Run() { try { Work(); } catch (Exception e) { Work(); } } }'
        }
        @{
            Name = 'single-letter type param'; Letter = 'T'
            Code = 'class Box<T> { }'
        }
        @{
            Name = 'single-letter underscore field'; Letter = '_x'
            Code = 'class Sample { int _x; }'
        }
        @{
            Name = 'single-letter pattern designation'; Letter = 'x'
            Code = 'class Sample { void Run(object value) { if (value is int x) { Work(x); } } }'
        }
        @{
            Name = 'single-letter deconstruction'; Letter = 'a'
            Code = 'class Sample { void Run((int, int) pair) { var (a, second) = pair; } }'
        }
        @{
            Name = 'single-letter method'; Letter = 'M'
            Code = 'class Sample { void M() { } }'
        }
        @{
            Name = 'single-letter property'; Letter = 'P'
            Code = 'class Sample { int P { get; set; } }'
        }
        @{
            Name = 'single-letter type'; Letter = 'C'
            Code = 'class C { }'
        }
        @{
            Name = 'single-letter linq range variable'; Letter = 'n'
            Code = 'class Sample { void Run(int[] items) { var query = from n in items select n; } }'
        }
        @{
            Name = 'single-letter label'; Letter = 'a'
            Code = 'class Sample { void Run() { a: return; } }'
        }
        @{
            Name = 'discard local and lambda'; Letter = ''
            Code = 'class Sample { void Run() { _ = 1; Func<int, int, int> sum = (_, second) => second; } }'
        }
        @{
            Name = 'multi-char type param'; Letter = ''
            Code = 'class Map<TKey> { }'
        }
        @{
            Name = 'multi-char local'; Letter = ''
            Code = 'class Sample { void Run() { int item = 1; } }'
        }
        @{
            Name = 'member access single-letter property'; Letter = ''
            Code = 'class Sample { int Run(Point point) { return point.X; } }'
        }
        @{
            Name = 'anonymous object property initializer'; Letter = ''
            Code = 'class Sample { void Run() { var item = new { X = 1 }; } }'
        }
        @{
            Name = 'nameless catch'; Letter = ''
            Code = 'class Sample { void Run() { try { Work(); } catch (Exception) { Work(); } } }'
        }
    )
    foreach ($case in $nameCases) {
        $index++
        $case.Unity = $true
        $case.Finding = [bool]$case.Letter
        $escaped = [regex]::Escape($case.Letter)
        $case.Diagnostic = "^Sample\.cs\(1,\d+\): GEN-8 single-letter name '$escaped'; spell the name out$"
        $case.Root = Join-Path $repository "case-$index"
        $null = [IO.Directory]::CreateDirectory((Join-Path $case.Root '.github/lint'))
        $null = [IO.Directory]::CreateDirectory((Join-Path $case.Root 'ProjectSettings'))
        [IO.File]::WriteAllText((Join-Path $case.Root '.github/lint/vendored-paths.txt'), '')
        [IO.File]::WriteAllText((Join-Path $case.Root 'ProjectSettings/ProjectVersion.txt'), '2022.3.22f1')
        [IO.File]::WriteAllText((Join-Path $case.Root 'Sample.cs'), $case.Code)
        $case.ExpectedCode = if ($case.Finding) { 1 } else { 0 }
    }
    $null = & git -C $repository init -q --template=
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the test repository.' }
    $null = & git -C $repository add -- . @untracked
    if ($LASTEXITCODE -ne 0) { throw 'Could not index the test cases.' }
    $throttle = [Math]::Max(2, [Math]::Floor([Environment]::ProcessorCount / 2))
    $allCases = @($cases) + @($unityCases) + @($nameCases)
    $check = {
        param([string] $Assembly, [string] $Root)
        $output = & dotnet $Assembly $Root 2>&1
        [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($output -join "`n").Trim() }
    }
    $jobs = @(foreach ($case in $allCases) {
            Start-ThreadJob -ThrottleLimit $throttle -ScriptBlock $check -ArgumentList $assembly, $case.Root
        })
    $results = @(foreach ($job in $jobs) { Receive-Job -Job $job -Wait -AutoRemoveJob })
    for ($position = 0; $position -lt $allCases.Count; $position++) {
        $case = $allCases[$position]
        $result = $results[$position]
        $isMatch = if (-not $case.Unity) { $result.Text -ceq $case.Expected }
        elseif ($case.Finding) { $result.Text -cmatch $case.Diagnostic }
        else { $result.Text -ceq '' }
        if ($result.Code -ne $case.ExpectedCode -or -not $isMatch) {
            $wanted = "exit $($case.ExpectedCode) and '$($case.Expected)'"
            throw "$($case.Name) expected $wanted; got exit $($result.Code) and '$($result.Text)'"
        }
        Write-Host "ok $($case.Name)"
    }
    Write-Host "All $index CSharpStyle cases passed."
} finally {
    $resolvedSandbox = [IO.Path]::GetFullPath($sandbox)
    $isTemporary = $resolvedSandbox.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase)
    if (-not $isTemporary -or $resolvedSandbox -eq $temporaryRoot) {
        throw "Refusing to remove a directory outside the temporary root: $resolvedSandbox"
    }
    Remove-Item -LiteralPath $resolvedSandbox -Recurse -Force
}
exit 0
