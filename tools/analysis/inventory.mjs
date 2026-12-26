import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

const [, , dir, output] = process.argv;
const assets = readdirSync(dir).filter(f => /\.(tar\.gz|tgz|zip)$/.test(f)).sort();
if (!assets.length) throw new Error("No release archives to inventory");
mkdirSync(output, {recursive: true});
for (const name of assets) {
  const archive = join(dir, name);
  const report = join(output, name + ".syft.json");
  execFileSync("syft", ["file:" + archive, "--select-catalogers", "+javascript-package-cataloger", "-o", "syft-json=" + report], {
    stdio: "inherit",
    env: {...process.env, SYFT_CHECK_FOR_APP_UPDATE: "false", SYFT_FILE_METADATA_SELECTION: "all"},
  });
  const {source, files, artifacts} = JSON.parse(readFileSync(report));
  const digest = createHash("sha256").update(readFileSync(archive)).digest("hex");
  if (source.version !== "sha256:" + digest || !files?.some(f => f.metadata.type === "RegularFile")) {
    throw new Error("Missing file inventory or mismatched archive digest for " + name);
  }
  console.log(`${name}: ${files.length} entries, ${artifacts.length} recognized packages`);
}
