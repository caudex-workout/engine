import { fileURLToPath } from "node:url";
import { readFileSync, writeFileSync } from "node:fs";
import { chromium } from "../tests/e2e/node_modules/playwright/index.mjs";

const file = name => new URL(name, import.meta.url);
const app = "../examples/browser/";
const lime = "#c8f135", dark = "#101411", paper = "#f1efe8";
const svg = (width, height, body) =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}">\n  <title>Caudex</title>\n  ${body}\n</svg>\n`;

// Inline each source so GitHub and offline clients need no external SVG resources.
function artwork(name) {
  const source = readFileSync(file(name + ".svg"), "utf8");
  const shape = source.match(/<path [^>]+\/>/)[0];
  const width = Number(source.match(/viewBox="0 0 (\d+)/)[1]);
  return (color, size = width, x = 0, y = 0) =>
    `<g fill="${color}" transform="translate(${x} ${y}) scale(${size / width})">${shape}</g>`;
}
const logo = artwork("logo"), word = artwork("wordmark"), compact = artwork("compact");
const tile = (mark, size) => {
  const inset = (512 - size) / 2;
  return svg(512, 512, `<rect width="512" height="512" fill="${dark}"/>` +
    mark(lime, size, inset, inset));
};

const version = process.argv[2];
if (version && !/^v\d+\.\d+\.\d+([-+.][a-zA-Z0-9.-]+)?$/.test(version)) {
  throw new Error("Expected a release tag such as v0.1.0");
}
const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  async function png(name, body, width, height = width) {
    await page.setViewportSize({ width, height });
    await page.setContent(`<style>body{margin:0;background:${dark}}svg{display:block;width:100%}</style>${body}`);
    await page.screenshot({ path: fileURLToPath(file(name)) });
  }

  function card(label) {
    return svg(1280, 640, `
      <rect width="1280" height="640" fill="${dark}"/>
      ${logo(lime, 424, 80, 108)}
      ${word(paper, 576, 602, 222)}
      <text x="610" y="420" font-family="Arial, sans-serif" font-size="32"
        letter-spacing="4" fill="${lime}">${label}</text>`);
  }
  if (version) {
    const label = "RELEASE  /  " + version;
    if (label.length > 24) throw new Error("Release label too wide");
    await png(`caudex-${version}.png`, card(label), 1280, 640);
  } else {
    const save = (name, data) => writeFileSync(file(name), data);
    save("logo-white.svg", svg(460, 460, logo("#fff")));
    save("on-light.svg", svg(548, 168, logo(dark, 168) + word(dark, 356, 192, 44)));
    save("on-dark.svg", svg(548, 168, logo(lime, 168) + word(paper, 356, 192, 44)));
    save(app + "mark.svg", svg(32, 32, compact(lime)));
    const favicon = tile(compact, 480);
    save(app + "favicon.svg", favicon);
    await png(app + "favicon-32.png", favicon, 32);
    for (const size of [180, 192, 512]) {
      const name = size === 180 ? "apple-touch-icon" : "icon-" + size;
      await png(app + name + ".png", tile(logo, 448), size);
    }
    await png(app + "maskable-512.png", tile(logo, 384), 512);
    await png("social.png", card("WORKOUT ENGINE"), 1280, 640);
    await png("release.png", card("RELEASE NOTES"), 1280, 640);
  }
} finally {
  await browser.close();
}
