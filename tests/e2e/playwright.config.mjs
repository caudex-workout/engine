import { defineConfig, devices } from "@playwright/test";

if (!process.env.CAUDEX_RUN) throw new Error("Use node tests/e2e/run.mjs local");
const { baseURL, profile } = JSON.parse(process.env.CAUDEX_RUN);
export default defineConfig({
  testDir: "./specs",
  forbidOnly: profile !== "local",
  workers: 2,
  reporter: "list",
  timeout: profile === "post" ? 120_000 : 30_000,
  use: {
    baseURL, timezoneId: "UTC", locale: "en-US",
    screenshot: "only-on-failure", trace: "retain-on-failure",
  },
  projects: [
    { name: "chromium", use: { ...devices["Desktop Chrome"] } },
    { name: "webkit", use: { ...devices["Desktop Safari"] } },
    { name: "mobile-chromium", use: { ...devices["Pixel 7"] } },
    { name: "mobile-webkit", use: { ...devices["iPhone 13"] } },
  ],
});
