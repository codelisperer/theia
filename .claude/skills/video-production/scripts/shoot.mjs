// Screenshots of a local page at 1440x900 and 390x844 (phone), dark and light: node shoot.mjs <page.html> <out-prefix>
// Also prints the size and poster of the first video[data-loop-video], to check a video embed.
import { createRequire } from "node:module";
// puppeteer-core is not bundled: point PUPPETEER_DIR at any folder whose node_modules has it (npm i puppeteer-core there).
const require = createRequire((process.env.PUPPETEER_DIR || process.cwd()) + "/package.json");
const puppeteer = require("puppeteer-core");
const [,, page_, out] = process.argv;
const browser = await puppeteer.launch({ executablePath: process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", headless: "new", args: ["--allow-file-access-from-files"] });
for (const [w, h, mobile] of [[1440, 900, false], [390, 844, true]]) for (const scheme of ["dark", "light"]) {
  const p = await browser.newPage();
  await p.setViewport({ width: w, height: h, deviceScaleFactor: 1, isMobile: mobile, hasTouch: mobile });
  await p.emulateMediaFeatures([{ name: "prefers-color-scheme", value: scheme }]);
  await p.goto("file://" + page_, { waitUntil: "load" });
  await new Promise(r => setTimeout(r, 1500));
  await p.screenshot({ path: `${out}-${w}-${scheme}.png` });
  const err = await p.evaluate(() => { const v = document.querySelector("video[data-loop-video]"); return v ? `video ${v.getBoundingClientRect().width}x${v.getBoundingClientRect().height} poster=${v.poster.split('/').pop()}` : "no video"; });
  console.log(w, scheme, err);
  await p.close();
}
await browser.close();
