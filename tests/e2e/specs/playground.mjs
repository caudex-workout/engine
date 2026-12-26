import { readFileSync } from "node:fs";
import { expect } from "../test.mjs";

const fixture = new URL("../fixtures/athlete-v1.json", import.meta.url);
export const athlete = JSON.parse(readFileSync(fixture, "utf8"));

export async function openPlayground(page) {
  await page.goto("./");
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
