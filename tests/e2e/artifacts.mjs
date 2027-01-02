import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { bundleBrowser } from "../browser_bundle.mjs";

const root = resolve(import.meta.dirname, "../../zig-out/e2e");
export const site = join(root, "site");
const engine = "packages/npm/workout-engine";
const archive = join(root, "engine.tgz");
const metadata = join(root, "provenance.json");
export const assets = ["index.html", "styles.css", "training.css", "install.js",
  "manifest.webmanifest", "mark.svg", "favicon.svg", "favicon-32.png", "apple-touch-icon.png",
  "icon-192.png", "icon-512.png", "maskable-512.png", "adaptive.json", "upper-lower.json", "dist/app.js",
  "dist/indexeddb-workout.js", "wasm/caudex.wasm"];
const digest = path => createHash("sha256").update(readFileSync(path)).digest("hex");
const read = path => JSON.parse(readFileSync(path, "utf8"));
const output = (cmd, ...args) => execFileSync(cmd, args, { encoding: "utf8", maxBuffer: 16 << 20 }).trimEnd();
const run = (cmd, ...args) => execFileSync(cmd, args, { stdio: "inherit" });

function source() {
  // Include unstaged and new inputs. Test edits alone should allow rapid reruns.
  const paths = output("git", "ls-files", "-z", "--cached", "--others", "--exclude-standard",
    "--", ".", ":!release", ":!docs", ":!.github", ":!tests");
  const hash = createHash("sha256");
  for (const path of paths.split("\0").filter(Boolean).sort()) {
    if (existsSync(path)) hash.update(path).update("\0").update(digest(path));
  }
  hash.update(digest("tests/browser_bundle.mjs")).update(digest("tests/e2e/artifacts.mjs"));
  return {
    revision: output("git", "rev-parse", "HEAD"),
    dirty: Boolean(output("git", "status", "--porcelain", "--", ".", ":!release")),
    inputs: hash.digest("hex"),
  };
}

function pack(directory, project) {
  const [result] = JSON.parse(output("npm", "pack", "--json", "--ignore-scripts",
    "--pack-destination", project, resolve(directory)));
  return join(project, result.filename);
}

async function build(project, candidate) {
  if (!candidate) run("zig", "build", "package-npm");
  copyFileSync(candidate || pack(engine, project), archive);
  const tarballs = [archive];
  for (const name of ["persistence", "persistence-indexeddb"]) {
    const directory = resolve("packages", name);
    rmSync(join(directory, "dist"), { recursive: true, force: true });
    run(process.execPath, join(engine, "node_modules/typescript/bin/tsc"), "-p", directory);
    tarballs.push(pack(directory, project));
  }
  run(process.execPath, "packages/exercise-catalog/scripts/build-package.mjs");
  tarballs.push(pack("packages/exercise-catalog", project));
  writeFileSync(join(project, "package.json"), '{"private":true,"type":"module"}');
  run("npm", "install", "--prefix", project, "--offline", "--ignore-scripts",
    "--no-audit", "--no-fund", ...tarballs);
  const browser = join(project, "browser");
  mkdirSync(browser);
  for (const entry of readdirSync("examples/browser").filter(name => name.endsWith(".js"))) {
    copyFileSync(join("examples/browser", entry), join(browser, entry));
  }
  for (const entry of ["app.js", "indexeddb-workout.js"]) {
    await bundleBrowser(project, entry);
  }
  for (const file of assets) {
    const from = file === "upper-lower.json" ? "examples/typescript-node" : file.includes("/") ? browser : "examples/browser";
    copyFileSync(join(from, file), join(site, file));
  }
  return read(join(project, "node_modules/@caudex-workout/engine/package.json")).version;
}

// Bind the worker to both the exact distribution and its caching implementation.
// The public manifest cannot hash the worker that embeds its own digest.
export function releaseWorker(files) {
  const source = readFileSync(new URL("../../examples/browser/worker.js", import.meta.url), "utf8");
  const id = createHash("sha256").update(source).update(JSON.stringify(files)).digest("hex");
  return source.replace("/* release */ null", JSON.stringify({ id, files }));
}

export async function prepare(reuse, candidate) {
  const before = source();
  if (reuse) {
    const saved = read(metadata);
    if (saved.origin !== "working tree" || saved.inputs !== before.inputs || saved.revision !== before.revision ||
        saved.worker !== digest(join(site, "sw.js")) ||
        saved.tarball !== digest(archive) || saved.identity !== digest(join(site, "build.json")) ||
        assets.some(file => saved.files[file] !== digest(join(site, file)))) {
      throw new Error("Stale or changed browser artifacts. Rerun without --reuse.");
    }
    return saved;
  }
  if (candidate && resolve(candidate).startsWith(root + "/")) {
    throw new Error("Supply the candidate from outside zig-out/e2e, which is rebuilt.");
  }
  rmSync(root, { recursive: true, force: true });
  for (const dir of ["dist", "wasm"]) mkdirSync(join(site, dir), { recursive: true });
  const project = mkdtempSync(join(tmpdir(), "caudex-browser-"));
  try {
    const version = await build(project, candidate);
    const after = source();
    if (before.inputs !== after.inputs || before.revision !== after.revision) {
      throw new Error("Sources changed during packaging. Rerun the build.");
    }
    // Stamp the HTML before hashing so the displayed identity travels with the tested site.
    const index = join(site, "index.html");
    const label = `Engine ${version} · source ${before.revision}${before.dirty ? " (modified)" : ""}`;
    // A returning browser may still have the previous release's module cached.
    const html = readFileSync(index, "utf8")
      .replace("./dist/app.js", `./dist/app.js?rev=${before.revision}`)
      .replace(/(\.\/(?:styles\.css|training\.css|install\.js))"/g, `$1?rev=${before.revision}"`);
    writeFileSync(index, html.replace("<!-- build-identity -->",
      `<p id="build-identity">${label.replaceAll("&", "&amp;").replaceAll("<", "&lt;")}</p>`));
    const identity = {
      ...before, version, origin: candidate ? "supplied tarball" : "working tree",
      tarball: digest(archive),
      files: Object.fromEntries(assets.map(file => [file, digest(join(site, file))])),
    };
    writeFileSync(join(site, "build.json"), JSON.stringify(identity, null, 2));
    const buildHash = digest(join(site, "build.json"));
    const worker = join(site, "sw.js");
    writeFileSync(worker, releaseWorker({ ...identity.files, "build.json": buildHash }));
    const saved = { ...identity, identity: buildHash, worker: digest(worker),
      builtAt: new Date().toISOString(), node: process.version, zig: output("zig", "version") };
    writeFileSync(metadata, JSON.stringify(saved, null, 2));
    return saved;
  } finally {
    rmSync(project, { recursive: true, force: true });
  }
}
