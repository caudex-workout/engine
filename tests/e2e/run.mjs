import { spawn } from "node:child_process";
import { once } from "node:events";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { extname, join, resolve } from "node:path";
import { assets, prepare, site } from "./artifacts.mjs";

const [profile = "local", ...args] = process.argv.slice(2);
const projects = {
  local: ["chromium"], pr: ["chromium", "mobile-chromium"],
  deploy: ["chromium", "mobile-chromium"], post: ["chromium"],
  verify: [], extended: [], release: [],
};
if (!Object.hasOwn(projects, profile)) throw new Error("Choose " + Object.keys(projects).join(", "));
function option(name) {
  const i = args.indexOf(name);
  if (i < 0) return;
  const [, value] = args.splice(i, 2);
  if (!value || value.startsWith("-")) throw new Error("Missing value for " + name);
  return value;
}
const tarball = option("--tarball");
const candidate = tarball && resolve(tarball);
const url = option("--url");
const revision = option("--revision");
const reuse = args.includes("--reuse");
if (reuse) args.splice(args.indexOf("--reuse"), 1);
if (reuse && profile !== "local") throw new Error("Only local runs allow --reuse");
if (candidate && profile !== "release") throw new Error("--tarball requires release");
if (profile !== "local" && args.length) throw new Error("Use local for Playwright filters");
if (profile !== "post" && (url || revision)) throw new Error("Remote options require post");

process.chdir(resolve(import.meta.dirname, "../.."));
let server, baseURL, provenance;
if (profile === "post") {
  if (!url || !/^https?:$/.test(new URL(url).protocol) || !url.endsWith("/engine/")) {
    throw new Error("Pass --url https://.../engine/");
  }
  baseURL = url;
  provenance = { url, revision };
  args.push("smoke.spec.mjs");
} else {
  provenance = await prepare(reuse, candidate);
  const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css",
    ".json": "application/json", ".wasm": "application/wasm", ".png": "image/png", ".svg": "image/svg+xml",
    ".webmanifest": "application/manifest+json" };
  // Serve only verified bytes. A concurrent build cannot change a running test.
  const files = new Map();
  for (const file of [...assets, "build.json", "sw.js"]) {
    files.set("/engine/" + file, readFileSync(join(site, file)));
  }
  server = createServer((req, res) => {
    const path = req.url.split("?")[0];
    const key = path === "/engine/" ? "/engine/index.html" : path;
    if (!files.has(key)) return res.writeHead(404).end();
    res.writeHead(200, { "Content-Type": types[extname(key)], "Cache-Control": "no-store" });
    res.end(files.get(key));
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  baseURL = "http://127.0.0.1:" + server.address().port + "/engine/";
}
const run = { profile, reuse, baseURL, provenance };
console.log(JSON.stringify(run, null, 2));
if (!args.some(arg => arg === "--project" || arg.startsWith("--project="))) {
  args.push(...projects[profile].map(name => "--project=" + name));
}
try {
  const child = spawn(process.execPath, ["node_modules/@playwright/test/cli.js", "test", ...args], {
    cwd: import.meta.dirname, stdio: "inherit",
    env: { ...process.env, CAUDEX_RUN: JSON.stringify(run) },
  });
  const [code] = await once(child, "exit");
  process.exitCode = code ?? 1;
} finally {
  server?.close();
}
