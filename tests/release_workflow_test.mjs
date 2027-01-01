import fs from "node:fs/promises";
import { mkdtemp, cp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { archiveEntries, writeTarGz } from "../tools/release/archive-utils.mjs";
import { installOperationBundle, operationFiles } from "../tools/release/operation-bundle.mjs";
import { releaseAssetManifest } from "../tools/release/artifact-manifest.mjs";
import {
  compilerLinkerTimeoutMs,
  fastCommandTimeoutMs,
  run,
} from "../tools/release/subprocess.mjs";
import { verifyCliRelease } from "../tools/release/verify-cli-release.mjs";
import { parseReleaseTag, validateRelease } from "../tools/release/validate-release.mjs";

if (fastCommandTimeoutMs !== 120_000 || compilerLinkerTimeoutMs !== 300_000) {
  throw new Error("release subprocess timeout categories changed unexpectedly");
}
if (fastCommandTimeoutMs >= compilerLinkerTimeoutMs) {
  throw new Error("compiler/linker timeout must exceed fast command timeout");
}

try {
  run(process.execPath, ["-e", "setTimeout(() => {}, 1000)"], {
    timeoutMs: 20,
    operation: "compiler invocation",
    platform: "windows-x86_64",
    contract: "C native-consumer compatibility",
  });
  throw new Error("timed-out compiler invocation unexpectedly succeeded");
} catch (error) {
  if (
    !error.message.includes("C native-consumer compatibility: compiler invocation timed out") ||
    !error.message.includes("platform:\n  windows-x86_64") ||
    !error.message.includes("timeout:\n  0.02s") ||
    !error.message.includes("spawnSync")
  ) {
    throw new Error(`compiler timeout diagnostics regressed:\n${error.message}`);
  }
}

try {
  run(process.execPath, ["-e", "console.error('compiler failed'); process.exit(3)"], {
    timeoutMs: 1000,
    operation: "compiler invocation",
    platform: "windows-x86_64",
    contract: "C native-consumer compatibility",
  });
  throw new Error("failed compiler invocation unexpectedly succeeded");
} catch (error) {
  if (
    !error.message.includes("failed command:") ||
    !error.message.includes("exit status:\n  3") ||
    !error.message.includes("compiler failed") ||
    error.message.includes("timed out")
  ) {
    throw new Error(`compiler failure diagnostics regressed:\n${error.message}`);
  }
}

const workflow = await fs.readFile(".github/workflows/release.yml", "utf8");
const verifyJob = workflow.slice(workflow.indexOf("\n  verify:"), workflow.indexOf("\n  publish:"));
let previous = -1;
for (const command of [
  "node tools/release/verify-release.mjs",
  "bash tools/analysis/dependencies.sh",
  "node tools/analysis/inventory.mjs release/assets release/inventory",
  "path: release/inventory",
  "name: release-staged-",
]) {
  const index = verifyJob.indexOf(command);
  if (index <= previous) throw new Error(`Missing or out-of-order release check: ${command}`);
  previous = index;
}
const browserWorkflow = await fs.readFile(".github/workflows/browser.yml", "utf8");

if (
  !browserWorkflow.includes('cron: "23 8 * * 1"') ||
  !browserWorkflow.includes("date -u -d '7 days ago'") ||
  !browserWorkflow.includes('actions/workflows/ci.yml/runs') ||
  !browserWorkflow.includes('-f branch=main -f event=push -f "created=>=$cutoff"') ||
  !browserWorkflow.includes("github.event_name != 'schedule' || needs.activity.outputs.recent == 'true'")
) {
  throw new Error("Scheduled browser qualification must check the preceding week of main pushes");
}
const ciWorkflow = await fs.readFile(".github/workflows/ci.yml", "utf8");
if (!ciWorkflow.includes("node tests/e2e/run.mjs pr")) {
  throw new Error("Required CI must exercise the production browser consumer");
}
const npmJob = workflow.slice(workflow.indexOf("\n  npm:"), workflow.indexOf("\n  c:"));
const browserGate = npmJob.indexOf('node tests/e2e/run.mjs release --tarball "$PWD/$tarball"');
if (
  browserGate < 0 ||
  npmJob.indexOf('node tests/npm_clean_smoke.mjs --tarball "$PWD/$tarball"') < 0 ||
  npmJob.indexOf("name: release-npm-") < browserGate ||
  npmJob.indexOf("name: browser-candidate-") < browserGate ||
  !npmJob.includes("zig-out/e2e/site/") ||
  !npmJob.includes("zig-out/e2e/provenance.json")
) {
  throw new Error("qualify the exact packed engine and retain the tested site before staging");
}
const browserJob = ciWorkflow.slice(ciWorkflow.indexOf("\n  browser:"), ciWorkflow.indexOf("\n  deploy:"));
const deployGate = browserJob.indexOf("node tests/e2e/run.mjs pr");
const mainOnly = "github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'workflow_dispatch')";
if (
  /^  push:/m.test(browserWorkflow) ||
  browserWorkflow.includes("uses: actions/deploy-pages@") ||
  !ciWorkflow.includes("push:\n    branches: [main]") ||
  !ciWorkflow.includes("  workflow_dispatch:") ||
  !browserJob.includes(mainOnly) ||
  deployGate < 0 ||
  browserJob.indexOf("uses: actions/upload-pages-artifact@") < deployGate ||
  !browserJob.includes("path: zig-out/e2e/site/") ||
  !ciWorkflow.includes("  native-windows:\n    name: Native compatibility (windows-latest)\n    runs-on: windows-latest") ||
  !ciWorkflow.includes("  native-macos:\n    name: Native compatibility (macos-latest)\n    runs-on: macos-latest") ||
  !ciWorkflow.split("\n  deploy:")[1]?.startsWith(`\n    if: ${mainOnly}\n    needs: [quality, canonical-check, native-windows, browser]\n`) ||
  !ciWorkflow.includes('[[ "$head_sha" == "$GITHUB_SHA" ]]') ||
  !ciWorkflow.includes("if: steps.head.outputs.current == 'true'") ||
  !ciWorkflow.includes("uses: actions/deploy-pages@") ||
  !ciWorkflow.includes("uses: ./.github/workflows/browser.yml") ||
  !ciWorkflow.split("\n  smoke:")[1]?.includes("permissions:\n      contents: read\n      actions: read") ||
  !ciWorkflow.includes("site_url: ${{ needs.deploy.outputs.url }}") ||
  !browserWorkflow.includes('node tests/e2e/run.mjs post --url "${SITE_URL:?}" --revision "$GITHUB_SHA"')
) {
  throw new Error("Required CI must gate Pages publication and smoke test the deployed revision");
}
const parsed = [
  ["v0.1.0", "0.1.0", false, "latest"],
  ["v0.1.1", "0.1.1", false, "latest"],
  ["v1.0.0", "1.0.0", false, "latest"],
  ["v0.2.0-rc.1", "0.2.0-rc.1", true, "next"],
];
for (const [tag, version, prerelease, npmTag] of parsed) {
  const result = parseReleaseTag(tag);
  if (result.version !== version || result.prerelease !== prerelease || result.npmTag !== npmTag) {
    throw new Error(`release tag parsing failed for ${tag}`);
  }
}
for (const invalid of ["0.1.0", "vfoo", "v0.1", "v01.2.3", "v1.2.3-"]) {
  try {
    parseReleaseTag(invalid);
    throw new Error(`invalid release tag was accepted: ${invalid}`);
  } catch (error) {
    if (error.message.startsWith("invalid release tag was accepted")) throw error;
  }
}

const fixtureRoot = await mkdtemp(path.join(tmpdir(), "caudex-release-validator-"));
try {
  await expectFailure(
    () => verifyCliRelease(fixtureRoot, "0.1.0", { checksums: new Map() }),
    "SHA256SUMS does not cover exactly the release CLI archives",
  );
  const stage = path.join(fixtureRoot, "native");
  const stem = "caudex-c-0.1.0-rc.1-aarch64-windows-gnu";
  const archive = path.join(fixtureRoot, stem + ".tar.gz");
  await installOperationBundle(stage);
  await writeTarGz(stage, archive, stem);
  const files = new Map((await archiveEntries(archive)).map(({ name, data }) => [name, data]));
  for (const file of operationFiles) {
    if (!files.get(`${stem}/${file}`)?.equals(await fs.readFile(file))) {
      throw new Error(`missing or altered offline contract in C archive: ${file}`);
    }
  }
  for (const relative of [
    "packages/npm/workout-engine/package.json",
    "packages/npm/workout-engine/package-lock.json",
    "build.zig.zon",
    "packages/zig/core/build.zig.zon",
    "packages/zig/sqlite/build.zig.zon",
    "packages/zig/exercise-catalog/build.zig.zon",
    "packages/zig/cli/build.zig.zon",
    "apps/caudex-cli/src/main.zig",
    "CHANGELOG.md",
    "tools/release/release-metadata.json",
  ]) {
    await fs.mkdir(path.dirname(path.join(fixtureRoot, relative)), { recursive: true });
    await cp(relative, path.join(fixtureRoot, relative), { recursive: true });
  }
  await validateRelease("v0.1.0", { root: fixtureRoot });
  const packagePath = path.join(fixtureRoot, "packages/npm/workout-engine/package.json");
  const packageMetadata = JSON.parse(await fs.readFile(packagePath, "utf8"));
  packageMetadata.version = "0.1.1";
  await fs.writeFile(packagePath, `${JSON.stringify(packageMetadata)}\n`);
  await expectFailure(() => validateRelease("v0.1.0", { root: fixtureRoot }), "package.json version");
  packageMetadata.version = "0.1.0";
  await fs.writeFile(packagePath, `${JSON.stringify(packageMetadata)}\n`);
  await fs.writeFile(path.join(fixtureRoot, "CHANGELOG.md"), "# Changelog\n\n## [Unreleased]\n");
  await expectFailure(() => validateRelease("v0.1.0", { root: fixtureRoot }), "CHANGELOG.md must contain");
} finally {
  await rm(fixtureRoot, { recursive: true, force: true });
}

const assets = await releaseAssetManifest("1.2.3");
const names = new Set(assets.map((asset) => asset.name));
for (const required of [
  "caudex-workout-engine-1.2.3.tgz",
  "caudex-workout-cli-1.2.3-x86_64-linux-gnu.tar.gz",
  "caudex-c-1.2.3-aarch64-windows-gnu.tar.gz",
  "caudex-zig-1.2.3-core.tar.gz",
  "SHA256SUMS",
  "release-manifest.json",
]) {
  if (!names.has(required)) throw new Error(`asset manifest is missing ${required}`);
}

for (const phrase of [
  'tags:\n      - "v*"',
  "workflow_dispatch:",
  "validate-release.mjs",
  "npm publish",
  "--dry-run",
  "--integrity",
  "--provenance",
  "gh release create",
  "--draft",
  "attest-build-provenance",
  "CAUDEX_NPM_AUTH_MODE",
  "cancel-in-progress: false",
  "--sqlite-source-file vendor/sqlite/sqlite3.c",
  "bundled official SQLite amalgamation",
]) {
  if (!workflow.includes(phrase)) throw new Error(`release orchestrator is missing ${phrase}`);
}
if (workflow.includes("v0.1.0") || workflow.includes("gh release edit v0.1.0")) {
  throw new Error("release orchestrator contains a hard-coded release version");
}
if (!workflow.includes("if: github.event_name == 'push'")) {
  throw new Error("workflow dispatch must remain rehearsal-only");
}
if (
  !workflow.includes('npm publish "$PWD/$tarball" --dry-run') ||
  workflow.includes('npm publish "$tarball"') ||
  workflow.includes('npm publish "release/')
) {
  throw new Error("npm publish must receive an explicit absolute local tarball path");
}
for (const obsolete of [".github/workflows/npm-release.yml", ".github/workflows/cli-release.yml", ".github/workflows/c-release.yml"]) {
  try {
    await fs.access(obsolete);
    throw new Error(`obsolete release workflow remains: ${obsolete}`);
  } catch (error) {
    if (error.message.startsWith("obsolete release workflow remains")) throw error;
  }
}
for (const helper of ["tools/release/package_cli.mjs", "tools/release/package_release_sources.mjs", "tools/release/verify-cli-release.mjs"]) {
  const source = await fs.readFile(helper, "utf8");
  const forbiddenRuntime = ["py", "thon"].join("");
  if (source.includes("0.1.0") || new RegExp(forbiddenRuntime, "i").test(source)) throw new Error(`${helper} contains a forbidden release-tool reference`);
}
console.log("release workflow, tag parsing, and asset manifest contracts passed");

async function expectFailure(operation, message) {
  try {
    await operation();
    throw new Error(`expected release validation failure containing ${message}`);
  } catch (error) {
    if (error.message.startsWith("expected release validation failure")) throw error;
    if (!error.message.includes(message)) throw error;
  }
}
