import { cp, mkdir } from "node:fs/promises";
import { join, resolve } from "node:path";
import { createRequire } from "node:module";
import { pathToFileURL } from "node:url";

// Resolve consumer imports from the isolated installation beside the example.
export async function bundleBrowser(project, entry = "app.js") {
  const browser = join(project, "browser");
  await mkdir(join(browser, "dist"), { recursive: true });
  await mkdir(join(browser, "wasm"), { recursive: true });
  await cp(
    join(
      project,
      "node_modules/@caudex-workout/engine/wasm/caudex.wasm",
    ),
    join(browser, "wasm/caudex.wasm"),
  );
  const packageRoot = resolve("packages/npm/workout-engine");
  const require = createRequire(join(packageRoot, "package.json"));
  const { rollup } = await import(pathToFileURL(require.resolve("rollup")));
  const { nodeResolve } = await import(
    pathToFileURL(require.resolve("@rollup/plugin-node-resolve"))
  );
  const bundle = await rollup({
    input: join(browser, entry),
    plugins: [
      nodeResolve(),
      {
        name: "packed-catalog",
        transform(source, id) {
          if (id.endsWith("/data/catalog.json")) {
            return `export default ${JSON.stringify(JSON.parse(source))};`;
          }
        },
      },
    ],
    onwarn(warning, warn) {
      if (warning.code === "UNRESOLVED_IMPORT") throw new Error(warning.message);
      warn(warning);
    },
  });
  try {
    await bundle.write({ file: join(browser, "dist", entry), format: "esm" });
  } finally {
    await bundle.close();
  }
}
