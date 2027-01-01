import { cp, readFile } from "node:fs/promises";
import { join, relative, resolve, sep } from "node:path";
import { pathToFileURL } from "node:url";
import { filesUnder } from "./archive-utils.mjs";

const repository = resolve(import.meta.dirname, "../..");
const index = "docs/contracts/operation-index.md";

async function files(directory, suffix) {
  const paths = await filesUnder(join(repository, directory));
  return paths.filter((path) => path.endsWith(suffix))
    .map((path) => relative(repository, path).split(sep).join("/"));
}

export const operationFiles = [
  index,
  ...await files("schemas", ".schema.json"),
  ...await files("fixtures/operations", ".json"),
].sort();

export async function installOperationBundle(directory) {
  for (const file of operationFiles) {
    await cp(join(repository, file), join(directory, file));
  }
  await verifyOperationBundle(directory);
}

// Resolve each reference twice against local maps only. Neither URI space may
// fall back to the network or a file elsewhere in the source checkout.
export async function verifyOperationBundle(directory) {
  const byId = new Map();
  const byPath = new Map();
  for (const file of operationFiles) {
    const path = join(directory, file);
    if (file === index) continue;
    const schema = JSON.parse(await readFile(path, "utf8"));
    byPath.set(pathToFileURL(path).href, schema);
    if (!file.endsWith(".schema.json")) continue;
    if (schema.$id !== `https://caudex.dev/${file}`) throw new Error(`unexpected schema ID in ${file}`);
    byId.set(schema.$id, schema);
  }
  const indexPath = join(directory, index);
  const guide = await readFile(indexPath, "utf8");
  for (const [, link] of guide.matchAll(/\]\(([^)]+)\)/g)) {
    resolveReference(byPath, pathToFileURL(indexPath), link);
  }
  for (const [path, schema] of byPath) {
    if (!path.endsWith(".schema.json")) continue;
    const pending = [schema];
    while (pending.length) {
      const value = pending.pop();
      if (!value || typeof value !== "object") continue;
      if (Object.hasOwn(value, "$ref")) {
        const fromId = resolveReference(byId, schema.$id, value.$ref);
        const fromPath = resolveReference(byPath, path, value.$ref);
        if (fromId !== fromPath) throw new Error(`inconsistent reference in ${path}: ${value.$ref}`);
      }
      pending.push(...Object.values(value));
    }
  }
}

function resolveReference(documents, base, reference) {
  const url = new URL(reference, base);
  const pointer = decodeURIComponent(url.hash.slice(1));
  url.hash = "";
  let value = documents.get(url.href);
  if (value === undefined || (pointer && !pointer.startsWith("/"))) {
    throw new Error(`unresolved reference in ${base}: ${reference}`);
  }
  for (const token of pointer.split("/").slice(1)) {
    const key = token.replaceAll("~1", "/").replaceAll("~0", "~");
    if (!Object.hasOwn(value, key)) throw new Error(`missing JSON pointer in ${base}: ${reference}`);
    value = value[key];
  }
  return value;
}
