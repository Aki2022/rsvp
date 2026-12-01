import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

// Keeps the project on pnpm: one pinned version, one lockfile, no npm in scripts or tasks, and every
// dependency install script either allowed or ignored on purpose. pnpm-lock.yaml does not record
// install scripts (no requiresBuild), so the last check reads the installed packages instead.

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relative) => readFileSync(path.join(root, relative), "utf8");
const manifest = JSON.parse(read("package.json"));
const pinned = /^pnpm@(\d+\.\d+\.\d+)$/.exec(manifest.packageManager ?? "")?.[1];

function listedBuildPolicy() {
  const workspace = read("pnpm-workspace.yaml");
  const names = new Set();
  for (const key of ["ignoredBuiltDependencies", "onlyBuiltDependencies"]) {
    const block = new RegExp(`^${key}:\\n((?:[ \\t]+-[ \\t]+.+\\n?)+)`, "m").exec(workspace)?.[1] ?? "";
    for (const line of block.split("\n")) {
      const name = line.replace(/^[ \t]+-[ \t]+/, "").replace(/^["']|["']$/g, "").trim();
      if (name) names.add(name);
    }
  }
  return names;
}

test("package.json pins an exact pnpm version", () => {
  assert.ok(pinned, `packageManager must be pnpm@<major.minor.patch>, got ${manifest.packageManager}`);
});

test("mise.toml declares the same pnpm version as packageManager", () => {
  const declared = /^pnpm\s*=\s*"([^"]+)"/m.exec(read("mise.toml"))?.[1];
  assert.ok(declared, "mise.toml must declare pnpm under [tools]");
  assert.equal(declared, pinned);
});

test("pnpm-lock.yaml is the only lockfile", () => {
  assert.ok(existsSync(path.join(root, "pnpm-lock.yaml")), "pnpm-lock.yaml is missing");
  for (const other of ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "bun.lock", "bun.lockb"]) {
    assert.equal(existsSync(path.join(root, other)), false, `${other} must not sit next to pnpm-lock.yaml`);
  }
});

test("package scripts and mise tasks do not call npm, npx, or yarn", () => {
  const commands = [
    ...Object.entries(manifest.scripts).map(([name, command]) => [`package.json scripts.${name}`, command]),
    ...[...read("mise.toml").matchAll(/^run\s*=\s*(.+)$/gm)].map((match) => ["mise.toml run", match[1]]),
  ];
  assert.ok(commands.length >= 6, `expected to inspect the package scripts and mise tasks, found ${commands.length}`);
  for (const [where, command] of commands) {
    assert.doesNotMatch(command, /\b(npm|npx|yarn)\b/, `${where} calls another package manager: ${command}`);
  }
});

test("every installed dependency with an install script is allowed or ignored on purpose", () => {
  const store = path.join(root, "node_modules", ".pnpm");
  assert.ok(existsSync(store), "node_modules/.pnpm is missing; run `pnpm install` first");

  const decided = listedBuildPolicy();
  const scanned = [];
  const undecided = [];
  for (const entry of readdirSync(store)) {
    const name = /^(@?[^@]+)@/.exec(entry)?.[1]?.replace("+", "/");
    if (!name) continue;
    const packageDirectory = path.join(store, entry, "node_modules", name);
    if (!existsSync(path.join(packageDirectory, "package.json"))) continue;
    scanned.push(name);
    const { scripts = {} } = JSON.parse(readFileSync(path.join(packageDirectory, "package.json"), "utf8"));
    const hasInstallScript =
      ["preinstall", "install", "postinstall"].some((hook) => hook in scripts) ||
      existsSync(path.join(packageDirectory, "binding.gyp"));
    if (hasInstallScript && !decided.has(name)) undecided.push(name);
  }

  assert.ok(scanned.includes("@raycast/api"), "the scan did not reach @raycast/api, so it checked nothing");
  assert.deepEqual(
    undecided,
    [],
    `add each to ignoredBuiltDependencies (or onlyBuiltDependencies) in pnpm-workspace.yaml: ${undecided.join(", ")}`,
  );
});
