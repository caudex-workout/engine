import { execFileSync, spawnSync } from "node:child_process";
import { writeFileSync } from "node:fs";

function zigFiles(...options) {
  return execFileSync("git", ["ls-files", "-z", ...options, "*.zig"], {
    encoding: "utf8",
  }).split("\0").filter(Boolean);
}

// An unstaged deletion still appears in the index until the change is staged.
const deleted = new Set(zigFiles("--deleted"));
const files = zigFiles("--cached", "--others", "--exclude-standard").filter(path => !deleted.has(path));
if (!files.length) throw new Error("No Zig inputs");
// This frontend can return a successful empty SARIF run for invalid Zig.
execFileSync("zig", ["fmt", "--check", ...files], { stdio: "inherit" });
const version = execFileSync("zwanzig", ["--version"], { encoding: "utf8" });
if (!version.includes("Zig frontend 0.16.0")) throw new Error("Wrong Zwanzig frontend");
const scan = spawnSync("zwanzig", ["--threads", "2", "--format", "sarif", ...files], {
  encoding: "utf8", maxBuffer: 64 * 1024 * 1024,
});
process.stderr.write(scan.stderr ?? "");
if (scan.error || ![0, 1].includes(scan.status) || !scan.stderr.includes("analysis complete") ||
    scan.stderr.includes("processing may be incomplete") ||
    !scan.stderr.includes(`discovered ${files.length} file(s)`)) {
  throw scan.error ?? new Error("Zwanzig did not complete the full scan");
}
const [{results}] = JSON.parse(scan.stdout).runs;
if ((scan.status === 1) !== (results.length > 0)) throw new Error("Unexpected Zwanzig status");
writeFileSync(process.argv[2] ?? "zwanzig.sarif", scan.stdout);
const defects = results.filter(r => r.level === "error");
console.log(`${files.length} files, ${results.length} findings, ${defects.length} errors`);
for (const r of defects) console.error(r.locations[0].physicalLocation, r.message.text);
if (defects.length) process.exitCode = 3;
