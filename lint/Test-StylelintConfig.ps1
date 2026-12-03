#!/usr/bin/env pwsh
#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = Split-Path -Parent $PSScriptRoot
$configSource = Join-Path $PSScriptRoot 'css/stylelint.config.mjs'
$picomatchPath = Join-Path $root 'node_modules/picomatch/index.js'

$stubPackage = '{"name":"stylelint","type":"module","exports":"./index.mjs"}'
$stubIndex = @'
export default {
  createPlugin(ruleName, rule) {
    return { ruleName, rule };
  },
  utils: {
    report({ ruleName, result, messageArgs }) {
      result.warnings.push({ rule: ruleName, text: messageArgs[0] });
    },
    ruleMessages(ruleName, messages) {
      return messages;
    },
  },
};
'@

$runnerScript = @'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const [sandboxDir, noGitDir, picomatchEntry] = process.argv.slice(2);
const picomatch = (await import(pathToFileURL(picomatchEntry).href)).default;

const toUnixPath = (value) => value.replaceAll(path.win32.sep, path.posix.sep).replace(/(?<!^)\/+/g, path.posix.sep);
const normalizeFilePath = (filePath) => {
  if (process.platform !== "win32") return filePath;
  const negated = filePath.startsWith("!");
  const positive = negated ? filePath.slice(1) : filePath;
  const lowered = positive.replace(/^[a-z]:/i, (drive) => drive.toLowerCase());
  const unixPath = toUnixPath(lowered);
  return negated ? `!${unixPath}` : unixPath;
};
const absolutizeGlob = (pattern, basedir) => {
  const negated = pattern.startsWith("!");
  const positive = negated ? pattern.slice(1) : pattern;
  const abs = toUnixPath(path.isAbsolute(positive) ? positive : path.join(basedir, positive));
  return negated ? `!${abs}` : abs;
};
const isIgnoredByConfig = (configDir, ignoreFiles, relPath) => {
  const globs = ignoreFiles.map((glob) => normalizeFilePath(absolutizeGlob(String(glob), configDir)));
  const target = normalizeFilePath(path.resolve(configDir, relPath));
  return globs.reduce(
    (matched, glob) =>
      glob.startsWith("!") ? matched && picomatch.isMatch(target, glob) : matched || picomatch.isMatch(target, glob),
    globs.every((glob) => glob.startsWith("!"))
  );
};
const lintCss = (config, configDir, relPath) => {
  if (isIgnoredByConfig(configDir, config.ignoreFiles, relPath)) return { ignored: true, warnings: [] };
  const text = readFileSync(path.join(configDir, relPath), "utf8");
  const decls = [];
  for (const match of text.matchAll(/([a-z-]+)\s*:\s*([^;!}]+?)(\s*!important)?\s*;/gi)) {
    decls.push({
      prop: match[1],
      value: match[2].trim(),
      important: Boolean(match[3]),
      parent: { type: "rule", selector: "a", selectors: ["a"] },
    });
  }
  const styles = {
    source: { inline: false, input: { file: path.join(configDir, relPath) } },
    walkComments() {},
    walkDecls(visitor) {
      for (const decl of decls) visitor(decl);
    },
  };
  const result = { warnings: [] };
  for (const plugin of config.plugins) {
    if (typeof plugin === "object" && plugin !== null && typeof plugin.rule === "function") {
      plugin.rule(true)(styles, result);
    }
  }
  return { ignored: false, warnings: result.warnings };
};

const config = (await import(pathToFileURL(path.join(sandboxDir, "stylelint.config.mjs")).href)).default;
const refs = config.referenceFiles.map((file) => toUnixPath(file));
const excludedFiles = [
  "ignored-dir/bad.css",
  "ignored-dir/calm.css",
  "ignored-[x]/bad.css",
  "sub/skip+(1).css",
  "ignored.css",
];
for (const excluded of excludedFiles) {
  assert.equal(refs.includes(excluded), false, `referenceFiles should exclude ${excluded}`);
}
for (const included of ["ignored-x/tracked.css", "sub/skip1.css", "src/tracked.css", "src/clean.css"]) {
  assert.equal(refs.includes(included), true, `referenceFiles should include ${included}`);
}

const ignoreCases = [
  { file: "ignored-dir/bad.css", ignored: true, minWarnings: 0 },
  { file: "ignored-[x]/bad.css", ignored: true, minWarnings: 0 },
  { file: "sub/skip+(1).css", ignored: true, minWarnings: 0 },
  { file: "ignored.css", ignored: true, minWarnings: 0 },
  { file: "ignored-x/tracked.css", ignored: false, minWarnings: 1 },
  { file: "sub/skip1.css", ignored: false, minWarnings: 1 },
  { file: "src/tracked.css", ignored: false, minWarnings: 2 },
  { file: "src/motion.css", ignored: false, minWarnings: 1 },
  { file: "src/clean.css", ignored: false, minWarnings: 0 },
];
for (const entry of ignoreCases) {
  const outcome = lintCss(config, sandboxDir, entry.file);
  assert.equal(outcome.ignored, entry.ignored, `${entry.file} ignored mismatch`);
  if (entry.minWarnings > 0) {
    const msg = `${entry.file} expected >= ${entry.minWarnings} warnings, got ${outcome.warnings.length}`;
    assert.ok(outcome.warnings.length >= entry.minWarnings, msg);
  } else {
    const msg = `${entry.file} expected 0 warnings, got ${JSON.stringify(outcome.warnings)}`;
    assert.equal(outcome.warnings.length, 0, msg);
  }
  process.stdout.write(`ok    ${entry.file}\n`);
}

const noGitConfig = (await import(pathToFileURL(path.join(noGitDir, "stylelint.config.mjs")).href)).default;
assert.ok(Array.isArray(noGitConfig.ignoreFiles) && noGitConfig.ignoreFiles.includes("**/node_modules/**"));
assert.deepEqual(noGitConfig.referenceFiles.map((file) => toUnixPath(file)), ["plain.css"]);
process.stdout.write("ok    non-git fallback\n");
'@

$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$sandbox = Join-Path $temporaryRoot ('stylelint-cfg-' + [guid]::NewGuid().ToString('N'))
$repoDir = Join-Path $sandbox 'repo'
$noGitDir = Join-Path $sandbox 'no-git'
$null = [IO.Directory]::CreateDirectory($repoDir)
$null = [IO.Directory]::CreateDirectory($noGitDir)

try {
    foreach ($target in @($repoDir, $noGitDir)) {
        Copy-Item -LiteralPath $configSource -Destination (Join-Path $target 'stylelint.config.mjs')
        $stubDir = Join-Path $target 'node_modules/stylelint'
        $null = [IO.Directory]::CreateDirectory($stubDir)
        [IO.File]::WriteAllText((Join-Path $stubDir 'package.json'), $stubPackage)
        [IO.File]::WriteAllText((Join-Path $stubDir 'index.mjs'), $stubIndex)
    }
    [IO.File]::WriteAllText((Join-Path $noGitDir 'plain.css'), "a { color: var(--accent); }`n")

    $git = @(Get-Command -Name git -CommandType Application)[0].Source
    $null = & $git -C $repoDir init --quiet --template=
    if ($LASTEXITCODE -ne 0) { throw "git init failed with exit code $LASTEXITCODE" }
    $null = & $git -C $repoDir config core.autocrlf false
    if ($LASTEXITCODE -ne 0) { throw "git config failed with exit code $LASTEXITCODE" }

    $gitignoreText = "node_modules/`nignored-dir/`nsub/skip+(1).css`nignored.css`n"
    [IO.File]::WriteAllText((Join-Path $repoDir '.gitignore'), $gitignoreText)
    foreach ($folder in @('ignored-dir', 'ignored-[x]', 'ignored-x', 'sub', 'src')) {
        $null = [IO.Directory]::CreateDirectory((Join-Path $repoDir $folder))
    }
    [IO.File]::WriteAllText((Join-Path $repoDir 'ignored-[x]/.gitignore'), "*`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'ignored-dir/bad.css'), "a { color: #ff0000; }`n")
    $calmCss = "@media (prefers-reduced-motion: reduce) { * { transition: none !important; } }`n"
    [IO.File]::WriteAllText((Join-Path $repoDir 'ignored-dir/calm.css'), $calmCss)
    [IO.File]::WriteAllText((Join-Path $repoDir 'ignored-[x]/bad.css'), "a { color: #ff0000; }`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'ignored-x/tracked.css'), "a { color: #ff0000; }`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'sub/skip+(1).css'), "a { color: #ff0000; }`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'sub/skip1.css'), "a { color: #ff0000; }`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'ignored.css'), "a { color: #ff0000; }`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'src/tracked.css'), "a { color: #ff0000 !important; }`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'src/motion.css'), "a { transition: opacity 200ms; }`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'src/clean.css'), "a { color: var(--accent); }`n")

    $tracked = @(
        '.gitignore', 'ignored-x/tracked.css', 'sub/skip1.css',
        'src/tracked.css', 'src/motion.css', 'src/clean.css'
    )
    $null = & $git -C $repoDir add -- @tracked
    if ($LASTEXITCODE -ne 0) { throw "git add failed with exit code $LASTEXITCODE" }

    $runnerPath = Join-Path $sandbox 'runner.mjs'
    [IO.File]::WriteAllText($runnerPath, $runnerScript)
    $node = @(Get-Command -Name node -CommandType Application)[0].Source
    & $node $runnerPath $repoDir $noGitDir $picomatchPath
    if ($LASTEXITCODE -ne 0) { throw "Stylelint config checks failed with exit code $LASTEXITCODE" }
    Write-Host 'All Stylelint config checks passed.'
} finally {
    $resolvedSandbox = [IO.Path]::GetFullPath($sandbox)
    $isTemporary = $resolvedSandbox.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase)
    if (-not $isTemporary -or $resolvedSandbox -eq $temporaryRoot) {
        throw "Refusing to remove a directory outside the temporary root: $resolvedSandbox"
    }
    Remove-Item -LiteralPath $resolvedSandbox -Recurse -Force
}
exit 0
