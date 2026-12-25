#!/usr/bin/env node
// Checks plugins against docs/sunmao.d.ts: misspelled functions, wrong
// arguments, namespaces used without the permission in the manifest, and
// texts missing from or unused in the plugin's translations.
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

const free = ["apiVersion", "image", "language", "plugin", "settings", "storage", "translate"];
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
  const calls = new Set();
  const texts = new Set([manifest.name, manifest.description]);
  for (const setting of manifest.settings ?? []) {
    texts.add(setting.title).add(setting.description).add(setting.placeholder);
    for (const option of setting.options ?? []) texts.add(option.title);
  }
  texts.delete(undefined);
  (function visit(node) {
    if (ts.isPropertyAccessExpression(node) && node.expression.getText?.() === "sunmao") used.add(node.name.text);
    if (ts.isPropertyAccessExpression(node) && node.expression.getText?.().startsWith("sunmao.")) {
      calls.add(`${node.expression.getText()}.${node.name.text}`.slice("sunmao.".length));
    }
    if (ts.isPropertyAccessExpression(node) && node.name.text === "bindHotkey") used.add("hotkey");
    if (ts.isCallExpression(node) && node.expression.getText() === "sunmao.translate") {
      if (ts.isStringLiteralLike(node.arguments[0])) texts.add(node.arguments[0].text);
      else found.push("sunmao.translate needs a literal text, or its translation cannot be checked");
    }
    ts.forEachChild(node, visit);
  })(program.getSourceFile(main));
  const permissions = manifest.permissions ?? [];
  // Two namespaces have a lesser permission for a part of their functions.
  const calledBeyond = (namespace, harmless) =>
    [...calls].some((call) => call.startsWith(namespace + ".") && !harmless.includes(call.split(".")[1]));
  if (used.delete("clipboard")) used.add(calledBeyond("clipboard", ["writeText", "writeImage"]) ? "clipboard" : "clipboardWrite");
  if (["fullScreen", "region"].some((name) => calls.has(`screenshot.${name}`))) {
    used.delete("screenshot");
    used.add("screen");
  }
  for (const name of used) {
    if (!free.includes(name) && !permissions.includes(name)) found.push(`manifest.json: uses "${name}" without the permission`);
  }
  for (const name of permissions) {
    if (!used.has(name)) found.push(`manifest.json: asks for "${name}" but does not use it`);
  }

  const locales = path.join(folder, "locales");
  for (const file of fs.existsSync(locales) ? fs.readdirSync(locales) : []) {
    let table = {};
    try { table = JSON.parse(fs.readFileSync(path.join(locales, file), "utf8")); } catch (error) { found.push(`locales/${file}: ${error.message}`); }
    for (const text of texts) if (!(text in table)) found.push(`locales/${file}: no translation for "${text}"`);
    for (const [text, translation] of Object.entries(table)) {
      if (!texts.has(text)) found.push(`locales/${file}: unused "${text}"`);
      const names = (value) => (String(value).match(/\{\w+\}/g) ?? []).sort().join();
      if (names(text) !== names(translation)) found.push(`locales/${file}: different {names} in "${text}"`);
    }
  }

  console.log(found.length ? `${manifest.id}\n  ${found.join("\n  ")}` : `${manifest.id}: ok`);
  problems += found.length;
}
process.exit(problems ? 1 : 0);
