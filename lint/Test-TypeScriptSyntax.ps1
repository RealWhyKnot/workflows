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

const cases = [
  { name: "as const", expression: "{ value: 1 } as const", expected: 0 },
  { name: "as const satisfies", expression: "{ value: 1 } as const satisfies Record<string, number>", expected: 0 },
  { name: "satisfies", expression: "{ value: 1 } satisfies Record<string, number>", expected: 0 },
  { name: "nested as const", expression: "{ nested: { value: 1 } as const }", expected: 0 },
  { name: "nested and outer as const", expression: "{ nested: { value: 1 } as const } as const", expected: 0 },
  { name: "nested as const satisfies", expression: "{ nested: { value: 1 } as const satisfies Foo }", expected: 0 },
  { name: "as Foo", expression: "{ value: 1 } as Foo", expected: 1 },
  { name: "as unknown as Foo", expression: "{ value: 1 } as unknown as Foo", expected: 1 },
  { name: "angle assertion", expression: "<Foo>{ value: 1 }", expected: 1 },
  { name: "as unknown", expression: "{ value: 1 } as unknown", expected: 1 },
  { name: "as any", expression: "{ value: 1 } as any", expected: 1 },
  { name: "as inline type", expression: "{ value: 1 } as { value: number }", expected: 1 },
  {
    name: "nested const in asserted object",
    expression: "{ nested: { value: 1 } as const } as { nested: Foo }",
    expected: 1,
  },
  { name: "nested assertion in const object", expression: "{ nested: { value: 1 } as Foo } as const", expected: 1 },
  { name: "assertion before satisfies", expression: "{ value: 1 } as Foo satisfies Foo", expected: 1 },
];
const html = "innerHTML or outerHTML";
const adjacent = "No insertAdjacentHTML";
const exec = "never exec or execSync";
const byName = "child_process by name";
const shell = "No shell: true";
const certificates = "Certificate checks";
const sql = "Bind SQL values";
const names = "single letters";
const security = [
  { name: "innerHTML assignment", code: "el.innerHTML = text;", match: html, expected: 1 },
  { name: "outerHTML assignment", code: "el.outerHTML = text;", match: html, expected: 1 },
  { name: "innerHTML append", code: "el.innerHTML += text;", match: html, expected: 1 },
  { name: "computed innerHTML", code: 'el["innerHTML"] = text;', match: html, expected: 1 },
  { name: "computed outerHTML", code: 'el["outerHTML"] = text;', match: html, expected: 1 },
  { name: "textContent assignment", code: "el.textContent = text;", match: html, expected: 0 },
  { name: "innerHTML read", code: "export const markup = el.innerHTML;", match: html, expected: 0 },
  { name: "insertAdjacentHTML", code: 'el.insertAdjacentHTML("beforeend", text);', match: adjacent, expected: 1 },
  { name: "insertAdjacentText", code: 'el.insertAdjacentText("beforeend", text);', match: adjacent, expected: 0 },
  { name: "document.write", code: "document.write(text);", match: adjacent, expected: 1 },
  { name: "document.writeln", code: "document.writeln(text);", match: adjacent, expected: 1 },
  { name: "window.document.write", code: "window.document.write(text);", match: adjacent, expected: 1 },
  { name: "stream write", code: "stream.write(text);", match: adjacent, expected: 0 },
  {
    name: "named exec import",
    code: 'import { exec } from "node:child_process"; exec(text);',
    match: exec,
    expected: 1,
  },
  {
    name: "named execSync import",
    code: 'import { execSync } from "child_process"; execSync(text);',
    match: exec,
    expected: 1,
  },
  {
    name: "named spawn import",
    code: 'import { spawn, execFile } from "node:child_process"; spawn(text, []); execFile(text, []);',
    match: exec,
    expected: 0,
  },
  {
    name: "named spawn import by name",
    code: 'import { spawn } from "node:child_process"; spawn(text, []);',
    match: byName,
    expected: 0,
  },
  { name: "exec from another module", code: 'import { exec } from "./exec"; exec(text);', match: exec, expected: 0 },
  {
    name: "namespace import",
    code: 'import * as cp from "node:child_process"; cp.exec(text);',
    match: byName,
    expected: 1,
  },
  { name: "default import", code: 'import cp from "child_process"; cp.exec(text);', match: byName, expected: 1 },
  {
    name: "type-only namespace import",
    code: 'import type * as cp from "node:child_process"; export type Options = cp.SpawnOptions;',
    match: byName,
    expected: 0,
  },
  {
    name: "type-only default import",
    code: 'import type cp from "child_process"; export type Options = typeof cp;',
    match: byName,
    expected: 0,
  },
  {
    name: "namespace import of another module",
    code: 'import * as path from "node:path"; path.join(text);',
    match: byName,
    expected: 0,
  },
  {
    name: "dynamic import exec",
    code: 'const { exec } = await import("node:child_process"); exec(text);',
    match: exec,
    expected: 1,
  },
  {
    name: "dynamic import execSync",
    code: 'const { execSync } = await import("child_process"); execSync(text);',
    match: exec,
    expected: 1,
  },
  {
    name: "dynamic import execFile",
    code: 'const { execFile } = await import("node:child_process"); execFile(text, []);',
    match: exec,
    expected: 0,
  },
  {
    name: "dynamic import whole module",
    code: 'const cp = await import("node:child_process"); cp.spawn(text, []);',
    match: byName,
    expected: 1,
  },
  {
    name: "dynamic import member exec",
    code: '(await import("node:child_process")).exec(text);',
    match: exec,
    expected: 1,
  },
  {
    name: "require destructure exec",
    code: 'const { exec } = require("child_process"); exec(text);',
    match: exec,
    expected: 1,
  },
  {
    name: "require destructure spawn",
    code: 'const { spawn } = require("node:child_process"); spawn(text, []);',
    match: exec,
    expected: 0,
  },
  {
    name: "require whole module",
    code: 'const cp = require("child_process"); cp.spawn(text, []);',
    match: byName,
    expected: 1,
  },
  { name: "require member exec", code: 'require("child_process").exec(text);', match: exec, expected: 1 },
  { name: "require member execSync", code: 'require("node:child_process").execSync(text);', match: exec, expected: 1 },
  { name: "require member spawn", code: 'require("child_process").spawn(text, []);', match: exec, expected: 0 },
  { name: "child_process member exec", code: "child_process.exec(text);", match: exec, expected: 1 },
  { name: "regex exec is not child_process", code: "pattern.exec(text);", match: exec, expected: 0 },
  { name: "shell true", code: "run(text, [], { shell: true });", match: shell, expected: 1 },
  { name: "shell false", code: "run(text, [], { shell: false });", match: shell, expected: 0 },
  { name: "shell path", code: 'run(text, [], { shell: "/bin/bash" });', match: shell, expected: 0 },
  {
    name: "rejectUnauthorized false",
    code: "run(text, [], { rejectUnauthorized: false });",
    match: certificates,
    expected: 1,
  },
  {
    name: "rejectUnauthorized true",
    code: "run(text, [], { rejectUnauthorized: true });",
    match: certificates,
    expected: 0,
  },
  { name: "prepare template value", code: "db.prepare(`SELECT * FROM t WHERE id = ${id}`);", match: sql, expected: 1 },
  { name: "exec template value", code: "db.exec(`DELETE FROM t WHERE id = ${id}`);", match: sql, expected: 1 },
  { name: "query template value", code: "db.query(`SELECT * FROM t WHERE id = ${id}`);", match: sql, expected: 1 },
  { name: "prepare concatenation", code: 'db.prepare("SELECT * FROM t WHERE id = " + id);', match: sql, expected: 1 },
  {
    name: "exec concatenation",
    code: 'db.exec("DELETE FROM t WHERE name = \'" + text + "\'");',
    match: sql,
    expected: 1,
  },
  {
    name: "inline IN list",
    code: 'db.prepare(`SELECT * FROM t WHERE id IN (${ids.map(() => "?").join(",")})`);',
    match: sql,
    expected: 1,
  },
  { name: "prepare plain string", code: 'db.prepare("SELECT * FROM t WHERE id = ?");', match: sql, expected: 0 },
  {
    name: "prepare joined string literals",
    code: 'db.prepare("SELECT * FROM t " + "WHERE id = ?");',
    match: sql,
    expected: 0,
  },
  {
    name: "prepare literal joined to a value",
    code: 'db.prepare("SELECT * FROM t " + "WHERE id = " + id);',
    match: sql,
    expected: 1,
  },
  {
    name: "prepare template without values",
    code: "db.prepare(`SELECT * FROM t WHERE id = ?`);",
    match: sql,
    expected: 0,
  },
  {
    name: "placeholder helper const",
    code: "const query = `SELECT * FROM t WHERE id IN (${placeholders(ids.length)})`; db.prepare(query);",
    match: sql,
    expected: 0,
  },
  { name: "regex literal exec", code: "/a(b)/.exec(`${text}`);", match: sql, expected: 0 },
  { name: "regex variable exec", code: "re.exec(`${text}`);", match: sql, expected: 0 },
  { name: "named pattern exec", code: 'namePattern.exec("a" + text);', match: sql, expected: 0 },
  { name: "new RegExp exec", code: 'new RegExp("a").exec(`${text}`);', match: sql, expected: 0 },
  { name: "single-letter const", code: "export const x = 1;", rule: "id-length", expected: 1 },
  { name: "two-letter const", code: "export const id = 1;", rule: "id-length", expected: 0 },
  {
    name: "single-letter parameter",
    code: "export const next = [1].map((v) => v + 1);",
    rule: "id-length",
    expected: 1,
  },
  {
    name: "single-letter catch",
    code: "try { run(text, [], {}); } catch (e) { run(String(e), [], {}); }",
    rule: "id-length",
    expected: 1,
  },
  {
    name: "single-letter loop counter",
    code: "for (let i = 0; i < 2; i += 1) run(text, [], {});",
    rule: "id-length",
    expected: 1,
  },
  {
    name: "single-letter destructure",
    code: "const [a] = ids; run(String(a), [], {});",
    rule: "id-length",
    expected: 1,
  },
  { name: "single-letter class field", code: "export class Point { x = 1; }", rule: "id-length", expected: 1 },
  { name: "external property key", code: "run(text, [], { x: 1 });", rule: "id-length", expected: 0 },
  { name: "type parameter", code: "export type Box<T> = { value: T };", match: names, expected: 1 },
  { name: "spelled type parameter", code: "export type Box<Item> = { value: Item };", match: names, expected: 0 },
  { name: "type alias", code: "export type T = string;", match: names, expected: 1 },
  { name: "interface", code: "export interface I { value: number }", match: names, expected: 1 },
  { name: "function type parameter", code: "export type Handler = (e: Event) => void;", match: names, expected: 1 },
  {
    name: "spelled function type parameter",
    code: "export type Handler = (event: Event) => void;",
    match: names,
    expected: 0,
  },
  {
    name: "method signature parameter",
    code: "export type Api = { send(m: string): void };",
    match: names,
    expected: 1,
  },
  { name: "index signature key", code: "export type Table = { [k: string]: number };", match: names, expected: 1 },
  { name: "declared function", code: "declare function f(a: string): void;", match: names, expected: 2 },
  { name: "enum and member", code: "export enum E { A }", match: names, expected: 2 },
  { name: "type property", code: "export type Point = { x: number };", match: names, expected: 0 },
  {
    name: "shorthand destructure",
    code: "const { x } = { x: id }; run(String(x), [], {});",
    match: names,
    expected: 1,
  },
  {
    name: "renamed destructure",
    code: "const { x: horizontal } = { x: id }; run(String(horizontal), [], {});",
    match: names,
    expected: 0,
  },
  {
    name: "shorthand destructure default",
    code: "const { x = 1 } = { x: id }; run(String(x), [], {});",
    rule: "id-length",
    expected: 1,
  },
  {
    name: "shorthand destructure default reported once",
    code: "const { x = 1 } = { x: id }; run(String(x), [], {});",
    match: names,
    expected: 0,
  },
  {
    name: "mapped type key",
    code: "export type Flags<Shape> = { [K in keyof Shape]: boolean };",
    match: names,
    expected: 1,
  },
  {
    name: "spelled mapped type key",
    code: "export type Flags<Shape> = { [Key in keyof Shape]: boolean };",
    match: names,
    expected: 0,
  },
  {
    name: "parameter property",
    code: "export class Point { constructor(private v: number) { run(String(this.v), [], {}); } }",
    match: names,
    expected: 1,
  },
  {
    name: "spelled parameter property",
    code: "export class Point { constructor(private value: number) { run(String(this.value), [], {}); } }",
    match: names,
    expected: 0,
  },
  {
    name: "import without alias",
    code: 'import { z } from "zod"; run(String(z), [], {});',
    rule: "local/import-name",
    expected: 1,
  },
  {
    name: "import with alias",
    code: 'import { z as zod } from "zod"; run(String(zod), [], {});',
    rule: "local/import-name",
    expected: 0,
  },
  {
    name: "single-letter alias reported once",
    code: 'import { zod as q } from "zod"; run(String(q), [], {});',
    rule: "local/import-name",
    expected: 0,
  },
  {
    name: "single-letter alias",
    code: 'import { zod as q } from "zod"; run(String(q), [], {});',
    rule: "id-length",
    expected: 1,
  },
  { name: "tuple labels", code: "export type Pair = [a: string, b: number];", match: names, expected: 2 },
  {
    name: "spelled tuple labels",
    code: "export type Pair = [first: string, second: number];",
    match: names,
    expected: 0,
  },
  { name: "statement label", code: "a: for (;;) { break a; }", match: names, expected: 1 },
  { name: "spelled statement label", code: "outer: for (;;) { break outer; }", match: names, expected: 0 },
  { name: "underscore parameter", code: "export const next = ids.map((_) => 1);", rule: "id-length", expected: 1 },
  {
    name: "spelled underscore parameter",
    code: "export const next = ids.map((_entry) => 1);",
    rule: "id-length",
    expected: 0,
  },
  { name: "eval", code: "eval(text);", rule: "no-eval", expected: 1 },
  { name: "no eval", code: "JSON.parse(text);", rule: "no-eval", expected: 0 },
  { name: "new Function", code: 'new Function("a", "return a");', rule: "no-new-func", expected: 1 },
  { name: "Function call", code: 'Function("return 1");', rule: "no-new-func", expected: 1 },
  { name: "arrow function", code: "export const identity = (a: string) => a;", rule: "no-new-func", expected: 0 },
  { name: "javascript URL", code: 'location.href = "javascript:void(0)";', rule: "no-script-url", expected: 1 },
  { name: "https URL", code: 'location.href = "https://example.com/";', rule: "no-script-url", expected: 0 },
];
const declarations = [
  "declare const el: HTMLElement;",
  "declare const text: string;",
  "declare const id: number;",
  "declare const ids: number[];",
  "declare const db: { prepare(sql: string): unknown; exec(sql: string): unknown; query(sql: string): unknown };",
  "declare const stream: { write(chunk: string): void };",
  "declare const re: RegExp;",
  "declare const pattern: RegExp;",
  "declare const namePattern: RegExp;",
  "declare const child_process: { exec(command: string): void };",
  "declare function run(command: string, args: string[], options: object): void;",
  "declare function placeholders(count: number): string;",
].join(" ");
const files = ["lint-snippet.ts", "lint-snippet.config.ts", "tests/lint-snippet.test.ts"];
const configs = ["lint/typescript/eslint.config.mjs", "eslint.config.mjs"];
const failures = [];
for (const config of configs) {
  const sweep = new ESLint({
    overrideConfigFile: config,
    overrideConfig: {
      files: ["**/*.ts"],
      languageOptions: {
        parserOptions: {
          tsconfigRootDir: process.cwd(),
          projectService: { allowDefaultProject: [...files, "lint-guards.*", "lint-security.ts"] },
        },
      },
    },
  });
  for (const test of security) {
    const name = `${config}: security: ${test.name}`;
    const code = `${declarations}\n${test.code}\nexport {};\n`;
    const [result] = await sweep.lintText(code, { filePath: "lint-security.ts" });
    try {
      assert.equal(result.fatalErrorCount, 0, JSON.stringify(result.messages));
      const matches = (message) =>
        test.rule
          ? message.ruleId === test.rule
          : message.ruleId === "no-restricted-syntax" && message.message.includes(test.match);
      const reports = result.messages.filter(matches);
      assert.equal(reports.length, test.expected, JSON.stringify(result.messages));
      process.stdout.write(`ok ${name}\n`);
    } catch (error) {
      failures.push(name);
      process.stderr.write(`FAIL ${name}: ${error.message}\n`);
    }
  }
}
for (const config of configs) {
  const eslint = new ESLint({
    overrideConfigFile: config,
    overrideConfig: {
      files: ["**/*.ts"],
      languageOptions: {
        parserOptions: {
          tsconfigRootDir: process.cwd(),
          projectService: { allowDefaultProject: [...files, "lint-guards.*"] },
        },
      },
    },
  });
  for (const filePath of files) {
    for (const test of cases) {
      const name = `${config}: ${filePath}: ${test.name}`;
      const code = `export type Foo = { value: number }; export const table = ${test.expression};`;
      const [result] = await eslint.lintText(code, { filePath });
      try {
        assert.equal(result.fatalErrorCount, 0, JSON.stringify(result.messages));
        assert.equal(result.warningCount, 0, JSON.stringify(result.messages));
        const reports = result.messages.filter((message) => message.ruleId === "no-restricted-syntax");
        assert.equal(reports.length, test.expected, JSON.stringify(result.messages));
        if (test.expected === 0) assert.deepEqual(result.messages, []);
        process.stdout.write(`ok ${name}\n`);
      } catch (error) {
        failures.push(name);
        process.stderr.write(`FAIL ${name}: ${error.message}\n`);
      }
    }
  }
  for (const extension of ["js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx"]) {
    const filePath = `lint-guards.${extension}`;
    const guards = new ESLint({
      overrideConfigFile: config,
      overrideConfig: {
        languageOptions: {
          parserOptions: {
            tsconfigRootDir: process.cwd(),
            projectService: extension.includes("t") ? { allowDefaultProject: [...files, "lint-guards.*"] } : false,
          },
        },
      },
    });
    const resolved = await guards.calculateConfigForFile(filePath);
    assert.equal(resolved.linterOptions.noInlineConfig, true, filePath);
    assert.equal(resolved.linterOptions.reportUnusedDisableDirectives, 2, filePath);
    const checks = [
      { name: "600 lines", code: "void 0;\n".repeat(600), rule: "max-lines", expected: 0 },
      { name: "601 lines", code: "void 0;\n".repeat(601), rule: "max-lines", expected: 1 },
      { name: "blank lines count", code: "\n".repeat(600) + "void 0;", rule: "max-lines", expected: 1 },
      { name: "comment lines count", code: "// text\n".repeat(600) + "void 0;", rule: "max-lines", expected: 1 },
      { name: "final newline is not a line", code: "\n".repeat(599) + "void 0;\n", rule: "max-lines", expected: 0 },
      {
        name: "dynamic delete",
        code: 'const values = { a: 1 }; const key = "a"; delete values[key];',
        rule: "@typescript-eslint/no-dynamic-delete",
        expected: 1,
      },
      {
        name: "static delete",
        code: 'const values = { a: 1 }; delete values["a"];',
        rule: "@typescript-eslint/no-dynamic-delete",
        expected: 0,
      },
      {
        name: "inline config cannot disable rules",
        code: [
          '/* eslint @typescript-eslint/no-dynamic-delete: off */',
          'const values = { a: 1 }; const key = "a"; delete values[key];',
        ].join("\n"),
        rule: "@typescript-eslint/no-dynamic-delete",
        expected: 1,
      },
    ];
    for (const check of checks) {
      const name = `${config}: ${filePath}: ${check.name}`;
      const [result] = await guards.lintText(check.code, { filePath });
      assert.equal(result.fatalErrorCount, 0, `${name}: ${JSON.stringify(result.messages)}`);
      const reports = result.messages.filter((message) => message.ruleId === check.rule);
      assert.equal(reports.length, check.expected, name);
    }
    process.stdout.write(`ok ${config}: ${filePath}: lint guards\n`);
  }
}
assert.equal(failures.length, 0, `${failures.length} TypeScript syntax checks failed.`);
process.stdout.write(`All ${configs.length * files.length * cases.length} TypeScript syntax checks passed.\n`);
process.stdout.write(`All ${configs.length * security.length} security selector checks passed.\n`);
process.stdout.write("All 128 lint guard checks passed.\n");
'@

Push-Location -LiteralPath $root
try {
    $node = @(Get-Command -Name node -CommandType Application)[0].Source
    $script | & $node --input-type=module -
    if ($LASTEXITCODE -ne 0) { throw "TypeScript syntax checks failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}
exit 0
