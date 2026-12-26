import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import assert from "node:assert/strict";

const rules = resolve("tools/analysis/semgrep.yml");
function scan(cwd, files, output) {
  const image = process.env.SEMGREP_IMAGE;
  const args = ["scan", "--config", image ? "/rules.yml" : rules, "--metrics=off", "--disable-version-check",
    "--project-root", ".", "--no-git-ignore", "--max-target-bytes=0", "--json", ...output, ...files];
  if (image) {
    args.unshift("run", "--rm", "--network=none", "--user", `${process.getuid()}:${process.getgid()}`,
      "-e", "HOME=/tmp", "-v", resolve(cwd) + ":/src", "-v", rules + ":/rules.yml:ro",
      "-w", "/src", "--entrypoint", "semgrep", image);
  }
  return JSON.parse(execFileSync(image ? "docker" : "semgrep", args, {
    cwd, encoding: "utf8", stdio: ["ignore", "pipe", "inherit"], maxBuffer: 32 * 1024 * 1024,
  }));
}

// Semgrep CE misparses TS 5 type-only star exports. Parse these as ordinary
// re-exports in the scan copy only. Keep every byte offset and line unchanged.
function scanSource(path, source) {
  if (!path.endsWith(".ts")) return source;
  return source.replace(/^export type (\* from "[^"\n]+";)$/gm, "export      $1");
}

const temp = mkdtempSync(join(tmpdir(), "caudex-semgrep-"));
try {
  const file = "packages/npm/workout-engine/src/canonical.ts";
  const fixture = [
    'export type * from "../types/adaptation.js";',
    'new Function("return 1");', 'spawn(cmd, [], {shell: true});',
    'target.innerHTML = input;', 'Date.now();', 'parseFloat(amount);',
    'target.textContent = input;', 'spawn(cmd, args);', 'target.innerHTML = "";',
  ].join("\n");
  const normalized = scanSource(file, fixture);
  assert.equal(normalized.length, fixture.length);
  assert.equal(normalized.slice(fixture.indexOf("\n")), fixture.slice(fixture.indexOf("\n")));
  mkdirSync(dirname(join(temp, file)), { recursive: true });
  writeFileSync(join(temp, file), normalized);
  const test = scan(temp, [file], []);
  assert.deepEqual(test.errors, []);
  assert.deepEqual(test.results.map(r => [r.start.line, r.check_id.split(".").pop()]),
    ["dynamic-code", "shell", "dynamic-html", "ambient-input", "lossy-decimal"]
      .map((name, i) => [i + 2, "caudex-" + name]));

  const files = execFileSync("git", ["ls-files", "-z", "--cached", "--others", "--exclude-standard",
    "*.js", "*.mjs", "*.cjs", "*.ts", "*.tsx", "*.jsx"], { encoding: "utf8" }).split("\0").filter(Boolean);
  assert.ok(files.includes(file));
  for (const path of files) {
    mkdirSync(dirname(join(temp, path)), { recursive: true });
    writeFileSync(join(temp, path), scanSource(path, readFileSync(path, "utf8")));
  }
  const report = scan(temp, files, ["--sarif-output", "report.sarif"]);
  assert.deepEqual(report.paths.scanned.sort(), files.sort(), "Incomplete Semgrep scan");
  assert.deepEqual(report.errors, [], "Semgrep could not parse all sources");
  writeFileSync(process.argv[2] ?? "semgrep.sarif", readFileSync(join(temp, "report.sarif")));
  for (const r of report.results) {
    console.error(`${r.path}:${r.start.line}: ${r.check_id} ${r.extra.message}`);
  }
  if (report.results.length) process.exitCode = 3;
} finally {
  rmSync(temp, { recursive: true, force: true });
}
