import { readFileSync } from "node:fs";
import { expect } from "../test.mjs";

const fixture = new URL("../fixtures/athlete-v1.json", import.meta.url);
export const athlete = JSON.parse(readFileSync(fixture, "utf8"));

export async function openPlayground(page) {
  await page.goto("./#developer");
  await expect(page.locator("body")).toHaveAttribute("data-status", "passed");
}

export async function output(page, selector = "#output") {
  return JSON.parse(await page.locator(selector).textContent());
}

export async function run(page, request) {
  await page.locator("#request-editor").fill(JSON.stringify(request));
  await page.locator("#run-request").click();
  return output(page);
}

export async function stored(page) {
  return page.evaluate(async () => {
    const open = indexedDB.open("caudex-journal-v1");
    const db = await new Promise(resolve => { open.onsuccess = () => resolve(open.result); });
    const query = db.transaction("athletes").objectStore("athletes").getAll();
    const rows = await new Promise(resolve => { query.onsuccess = () => resolve(query.result); });
    db.close();
    return rows;
  });
}
