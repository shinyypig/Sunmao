#!/usr/bin/env node
// Checks plugins against docs/sunmao.d.ts: misspelled functions, wrong
// arguments, and namespaces used without the permission in the manifest.
//
//   node Scripts/check-plugins.js [plugin folder ...]     default: plugins/*
//
// Uses TypeScript from wherever there is one: installed as a package, or the
// one inside Visual Studio Code.
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..");

const ts = ["typescript", "/Applications/Visual Studio Code.app/Contents/Resources/app/extensions/node_modules/typescript"]
  .reduce((found, name) => {
    if (found) return found;
    try { return require(name); } catch { return null; }
  }, null);
if (!ts) {
  console.error("TypeScript not found: npm install -g typescript, or install Visual Studio Code");
  process.exit(2);
}

const free = ["apiVersion", "image", "plugin", "settings", "storage"];
const given = process.argv.slice(2);
const folders = given.length ? given : fs.readdirSync(path.join(root, "plugins")).map((name) => path.join(root, "plugins", name));
let problems = 0;

for (const folder of folders.filter((folder) => fs.existsSync(path.join(folder, "manifest.json")))) {
  const manifest = JSON.parse(fs.readFileSync(path.join(folder, "manifest.json"), "utf8"));
  const main = path.join(folder, manifest.main ?? "main.js");
  const found = [];

  const program = ts.createProgram([path.join(root, "docs/sunmao.d.ts"), main], {
    allowJs: true, checkJs: true, noEmit: true, strict: true, noImplicitAny: false, useUnknownInCatchVariables: false,
    target: ts.ScriptTarget.ES2023, lib: ["lib.es2023.d.ts", "lib.es2023.intl.d.ts"].filter((lib) =>
      fs.existsSync(path.join(path.dirname(ts.getDefaultLibFilePath({})), lib))), types: [],
    moduleDetection: ts.ModuleDetectionKind.Force,
  });
  for (const problem of ts.getPreEmitDiagnostics(program)) {
    const at = problem.file?.getLineAndCharacterOfPosition(problem.start);
    const where = problem.file ? `${path.basename(problem.file.fileName)}:${at.line + 1}: ` : "";
    found.push(where + ts.flattenDiagnosticMessageText(problem.messageText, "\n    "));
  }

  const used = new Set();
  (function visit(node) {
    if (ts.isPropertyAccessExpression(node) && node.expression.getText?.() === "sunmao") used.add(node.name.text);
    if (ts.isPropertyAccessExpression(node) && node.name.text === "bindHotkey") used.add("hotkey");
    ts.forEachChild(node, visit);
  })(program.getSourceFile(main));
  const permissions = manifest.permissions ?? [];
  for (const name of used) {
    if (!free.includes(name) && !permissions.includes(name)) found.push(`manifest.json: uses "${name}" without the permission`);
  }
  for (const name of permissions) {
    if (!used.has(name)) found.push(`manifest.json: asks for "${name}" but does not use it`);
  }

  console.log(found.length ? `${manifest.id}\n  ${found.join("\n  ")}` : `${manifest.id}: ok`);
  problems += found.length;
}
process.exit(problems ? 1 : 0);
