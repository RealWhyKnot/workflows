#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = Split-Path -Parent $PSScriptRoot
$script = @'
import assert from "node:assert/strict";
import { ESLint } from "eslint";

const configs = ["eslint.config.mjs"];
const cases = [
  { path: "eslint-ignore-[x]/sample.ts", ignored: true },
  { path: "eslint-ignore-x/sample.ts", ignored: false },
  { path: "eslint-ignore-file/skip+(1).ts", ignored: true },
  { path: "eslint-ignore-file/skip1.ts", ignored: false },
  { path: "eslint-ignore-file/keep.ts", ignored: false },
  { path: "lint-snippet.ts", ignored: false },
  { path: "tests/lint-snippet.test.ts", ignored: false },
];
const failures = [];
for (const config of configs) {
  const eslint = new ESLint({ overrideConfigFile: config });
  for (const test of cases) {
    const name = `${config}: ${test.path}`;
    try {
      assert.equal(await eslint.isPathIgnored(test.path), test.ignored);
      process.stdout.write(`ok ${name}\n`);
    } catch (error) {
      failures.push(name);
      process.stderr.write(`FAIL ${name}: ${error.message}\n`);
    }
  }
}
assert.equal(failures.length, 0, `${failures.length} ESLint ignore checks failed.`);
process.stdout.write(`All ${configs.length * cases.length} ESLint ignore checks passed.\n`);
'@

$config = Join-Path $root 'eslint.config.mjs'
$shared = Join-Path $root 'lint/typescript/eslint.config.mjs'
if ([System.IO.File]::ReadAllText($config) -cne [System.IO.File]::ReadAllText($shared)) {
    throw 'eslint.config.mjs differs from lint/typescript/eslint.config.mjs.'
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) "eslint-ignores-$([guid]::NewGuid().ToString('N'))"
$modules = Join-Path $work 'node_modules'
$null = New-Item -ItemType Directory -Path $work
try {
    Copy-Item -LiteralPath $config -Destination $work
    $linkType = $env:OS -eq 'Windows_NT' ? 'Junction' : 'SymbolicLink'
    $null = New-Item -ItemType $linkType -Path $modules -Target (Join-Path $root 'node_modules')
    [System.IO.File]::WriteAllText((Join-Path $work '.gitignore'), "node_modules/`n")
    $git = @(Get-Command -Name git -CommandType Application)[0].Source
    & $git -C $work init --quiet
    if ($LASTEXITCODE -ne 0) { throw "git init failed with exit code $LASTEXITCODE" }
    $checkDir = Join-Path $work 'eslint-ignore-[x]'
    $fileDir = Join-Path $work 'eslint-ignore-file'
    $null = New-Item -ItemType Directory -Path $checkDir
    $null = New-Item -ItemType Directory -Path $fileDir
    [System.IO.File]::WriteAllText((Join-Path $checkDir '.gitignore'), "*`n")
    [System.IO.File]::WriteAllText((Join-Path $checkDir 'sample.ts'), "export const sample = 1;`n")
    [System.IO.File]::WriteAllText((Join-Path $fileDir '.gitignore'), "skip+(1).ts`n")
    [System.IO.File]::WriteAllText((Join-Path $fileDir 'skip+(1).ts'), "export const skip = 1;`n")
    [System.IO.File]::WriteAllText((Join-Path $fileDir 'keep.ts'), "export const keep = 1;`n")
    Push-Location -LiteralPath $work
    try {
        $node = @(Get-Command -Name node -CommandType Application)[0].Source
        $script | & $node --input-type=module -
        if ($LASTEXITCODE -ne 0) { throw "ESLint ignore checks failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
} finally {
    if (Test-Path -LiteralPath $modules) { (Get-Item -LiteralPath $modules -Force).Delete() }
    Remove-Item -LiteralPath $work -Recurse -Force
}
exit 0
