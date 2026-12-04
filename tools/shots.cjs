// Dev helper: full-page screenshots of ./build (served on PORT) in light and dark.
// Usage: PW=/path/to/playwright-core PORT=18473 node tools/shots.cjs OUTDIR page... [--motion]
const { chromium } = require(process.env.PW);
const fs = require("fs");
const path = require("path");
const home = require("os").homedir();
const pwDir = path.join(home, ".cache/ms-playwright");
const exe = path.join(pwDir, fs.readdirSync(pwDir).find((d) => /^chromium-\d/.test(d)), "chrome-linux64/chrome");
const [out, ...pages] = process.argv.slice(2);
const widths = (process.env.WIDTHS || "320,768,1440").split(",").map(Number);
(async () => {
  const browser = await chromium.launch({ executablePath: exe, args: ["--no-sandbox"] });
  const page = await browser.newPage();
  for (const p of pages) for (const scheme of ["light", "dark"]) for (const w of widths) {
    await page.emulateMedia({ colorScheme: scheme, reducedMotion: "reduce" });
    await page.setViewportSize({ width: w, height: 900 });
    await page.goto(`http://127.0.0.1:${process.env.PORT}/${p}.html`);
    await page.screenshot({ path: `${out}/${process.env.PREFIX || ""}${p.replace(/\//g, "_")}-${scheme}-${w}.png`, fullPage: true });
  }
  if (process.env.MOTION) { // viewport shots while scrolling the landing page with motion on
    await page.emulateMedia({ colorScheme: process.env.MOTION, reducedMotion: "no-preference" });
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.goto(`http://127.0.0.1:${process.env.PORT}/index.html`);
    await page.waitForTimeout(3200);
    for (const y of (process.env.STOPS || "0,1900,2700,3500,4300").split(",").map(Number)) {
      await page.evaluate((y) => window.scrollTo({ top: y, behavior: "instant" }), y);
      await page.waitForTimeout(500);
      await page.screenshot({ path: `${out}/motion-${process.env.MOTION}-${y}.png` });
    }
  }
  await browser.close();
})();
