import { createHash } from "node:crypto";
import { once } from "node:events";
import { createServer } from "node:http";
import { releaseWorker } from "../artifacts.mjs";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

const digest = bytes => createHash("sha256").update(bytes).digest("hex");

test("installed shell reopens the laboratory and its fixtures without a network",
  async ({ page, context, baseURL }) => {
    await page.goto("./");
    await expect(page.locator("#offline-status")).toContainText("Offline ready");
    const manifest = await page.evaluate(async () => {
      const link = document.querySelector('link[rel="manifest"]');
      return (await fetch(link.href)).json();
    });
    expect(new URL(manifest.start_url, baseURL).href).toBe(baseURL);
    expect(manifest.display).toBe("standalone");
    expect(manifest.icons).toContainEqual(expect.objectContaining({
      purpose: "maskable", src: "./maskable-512.png", sizes: "512x512",
    }));
    await context.setOffline(true);
    const next = await context.newPage();
    const navigation = await next.goto("./#developer");
    expect(navigation.fromServiceWorker()).toBe(true);
    await expect(next.locator(".brand-mark")).toHaveCSS("mask-image", /mark\.svg/);
    const icons = await next.evaluate(async entries => {
      const links = document.querySelectorAll('link[rel="icon"], link[rel="apple-touch-icon"]');
      const sources = [...links].map(link => link.href).concat(entries.map(icon => icon.src), "./mark.svg");
      return Promise.all(sources.map(async src => {
        const image = new Image();
        image.src = src;
        await image.decode();
        return [new URL(src, document.baseURI).pathname.split("/").pop(), image.naturalWidth, image.naturalHeight];
      }));
    }, manifest.icons);
    expect(icons).toEqual(expect.arrayContaining([
      ["favicon-32.png", 32, 32], ["apple-touch-icon.png", 180, 180],
      ["icon-192.png", 192, 192], ["icon-512.png", 512, 512], ["maskable-512.png", 512, 512],
      ["favicon.svg", expect.any(Number), expect.any(Number)],
    ]));
    await expect(next.locator("#result-status")).toHaveText("Recommended");
    await next.locator("#adapt-run").click();
    await expect(next.locator("#adapt-summary")).toContainText("→ 4 fly sets");
    await next.reload();
    await expect(next.locator("#result-status")).toHaveText("Recommended");
  });

// Isolate each simulated rollout from other projects and workers. Serve the actual
// packaged site twice, with an inert custom WASM section marking the next binary.
async function rollout(baseURL) {
  const build = await (await fetch(baseURL + "build.json")).json();
  const files = new Map();
  for (const file of [...Object.keys(build.files), "build.json", "sw.js"]) {
    const response = await fetch(baseURL + file);
    files.set(file, {
      type: response.headers.get("content-type"),
      body: Buffer.from(await response.arrayBuffer()),
    });
  }
  const server = createServer((request, response) => {
    const pathname = new URL(request.url, baseURL).pathname;
    if (pathname === "/outside") {
      response.writeHead(200, { "Content-Type": "text/html" });
      return response.end("<title>Outside training</title>");
    }
    const path = pathname.slice("/engine/".length);
    const file = files.get(path || "index.html");
    if (!file) return response.writeHead(404).end();
    response.writeHead(200, { "Content-Type": file.type, "Cache-Control": "no-store" });
    response.end(file.body);
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  return {
    url: "http://127.0.0.1:" + server.address().port + "/engine/",
    close() {
      server.close();
      server.closeAllConnections();
    },
    deploy() {
      const wasm = files.get("wasm/caudex.wasm");
      const next = Buffer.concat([wasm.body, Buffer.from([0, 2, 1, 65])]);
      const index = files.get("index.html");
      index.body = Buffer.from(index.body.toString().replace("<title>", "<title>Updated "));
      build.files["wasm/caudex.wasm"] = digest(next);
      build.files["index.html"] = digest(index.body);
      const metadata = files.get("build.json");
      metadata.body = Buffer.from(JSON.stringify(build));
      files.get("sw.js").body = releaseWorker({ ...build.files, "build.json": digest(metadata.body) });
      return () => { wasm.body = next; };
    },
  };
}

test("reject a partial rollout and activate a complete update only after training windows close",
  async ({ page, baseURL }) => {
    const site = await rollout(baseURL);
    try {
      await page.goto(site.url);
      await expect(page.locator("#offline-status")).toContainText("Offline ready");
      const coach = page.locator("#coach");
      await coach.getByLabel("Name", { exact: true }).fill("Eli");
      for (const name of ["Create athlete & start guided program", "Generate workout", "Accept & start"]) {
        await coach.getByRole("button", { name, exact: true }).click();
      }
      const record = coach.getByRole("button", { name: "Record set", exact: true });
      await expect(record).toBeVisible();
      const finishRollout = site.deploy();
      const update = () => page.evaluate(async () => {
        const registration = await navigator.serviceWorker.ready;
        const result = new Promise(resolve => {
          registration.addEventListener("updatefound", () => {
            const worker = registration.installing;
            worker.addEventListener("statechange", () => {
              if (["installed", "redundant"].includes(worker.state)) resolve(worker.state);
            });
          }, { once: true });
        });
        await registration.update();
        return result;
      });
      expect(await update()).toBe("redundant");
      finishRollout();
      expect(await update()).toBe("installed");
      await expect(page.locator("#offline-status")).toContainText("Update ready");
      await expect(page).not.toHaveTitle(/^Updated/);
      await coach.getByLabel("Reps", { exact: true }).fill("7");
      await record.click();
      const workout = async () => (await stored(page))[0].tracking.snapshot.workouts[0];
      await expect.poll(async () => (await workout()).exercises[0].sets[0].status).toBe("completed");
      const saved = await workout();
      // Reopening immediately can create a new client of the old worker before
      // the browser has finished activating the waiting release.
      await page.goto(new URL("/outside", site.url).href);
      await page.waitForFunction(async () => {
        const registration = await navigator.serviceWorker.getRegistration("/engine/");
        return registration?.active?.state === "activated" && !registration.waiting;
      });
      await page.goto(site.url);
      await expect(page).toHaveTitle(/^Updated/);
      expect(await workout()).toEqual(saved);
      const binary = await page.evaluate(async () => {
        const wasm = await (await fetch("./wasm/caudex.wasm")).arrayBuffer();
        return WebAssembly.Module.customSections(await WebAssembly.compile(wasm), "A").length;
      });
      expect(binary).toBe(1);
      await expect(record).toBeVisible();
      await expect(page.locator("#offline-status")).toHaveText("Offline ready");
    } finally {
      site.close();
    }
  });

test("train offline across restarts and use accepted performance in the next session",
  async ({ page, context }) => {
    await page.goto("./");
    await expect(page.locator("#offline-status")).toContainText("Offline ready");
    await context.setOffline(true);
    expect((await page.reload()).fromServiceWorker()).toBe(true);
    const coach = page.locator("#coach");
    async function click(name) {
      await coach.getByRole("button", { name, exact: true }).click();
      await expect(coach).not.toHaveAttribute("inert", "");
      await expect(coach.getByRole("alert")).toHaveCount(0);
    }
    const journal = async () => (await stored(page))[0];
    await coach.getByText("Schedule, exercises & progression").click();
    await coach.getByLabel("Program progression").selectOption("double");
    await click("Create athlete & start guided program");
    await click("Generate workout");
    const first = (await journal()).preview.result.recommendation;
    const reps = recommendation => Number(recommendation.exercises
      .find(exercise => exercise.exerciseId === "bench").sets[0].targetMetrics
      .find(metric => metric.code === "repetitions").value.amount);
    expect(first.exercises.map(exercise => exercise.exerciseId)).toContain("bench");
    const sets = first.exercises.flatMap(exercise => exercise.sets);
    expect(sets).toHaveLength(6);
    await click("Accept & start");
    await click("Record set");
    const id = (await journal()).workoutId;
    await page.reload();
    await expect(coach).toContainText("1 set logged");
    for (let i = 1; i < sets.length; i++) await click("Record set");
    await click("Finish & review");
    const { evaluation, completion } = (await journal()).pending;
    expect(evaluation.ok).toBe(true);
    expect(completion.id).toBe(id);
    expect(completion.exercises.flatMap(exercise => exercise.sets)
      .every(set => set.status === "completed")).toBe(true);
    await click("Save workout");
    await page.goto("./#history");
    await page.reload();
    await coach.locator("summary").filter({ hasText: "Completed" }).click();
    await expect(coach).toContainText("Progression accepted");
    await page.goto("./#progress");
    await expect(coach).toContainText("1 of 1 resolved program sessions completed");
    await expect(coach.locator(".bar").filter({ hasText: "Chest" })).toHaveText("Chest · 6");
    await page.goto("./#today");
    await click("Generate workout");
    await click("Accept volume");
    const next = await journal();
    expect(next.entries).toHaveLength(1);
    expect(next.planning.state.revision).toBe(1);
    for (const lane of evaluation.progressionStateProposals) {
      expect(next.lanes[lane.stateId]).toEqual(lane.state);
    }
    expect(reps(next.preview.result.recommendation)).toBe(reps(first) + 1);
  });

test("detect a damaged runtime offline and repair the pinned release on reconnect",
  async ({ page, context }) => {
    await page.goto("./");
    const status = page.locator("#offline-status");
    await expect(status).toContainText("Offline ready");
    await context.setOffline(true);
    await page.evaluate(async () => {
      const name = (await caches.keys()).find(key => key.startsWith("caudex-shell:"));
      const cache = await caches.open(name);
      await cache.put("./wasm/caudex.wasm", new Response("damaged runtime"));
      document.dispatchEvent(new Event("visibilitychange"));
    });
    await expect(status).toContainText("Offline access unavailable");
    await context.setOffline(false);
    await expect(status).toContainText("Offline ready");
    await context.setOffline(true);
    const reopened = await context.newPage();
    expect((await reopened.goto("./#developer")).fromServiceWorker()).toBe(true);
    await expect(reopened.locator("#result-status")).toHaveText("Recommended");
  });
