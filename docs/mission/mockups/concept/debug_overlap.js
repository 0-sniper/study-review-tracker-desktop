// One-off debug: sidebar geometry at 200% text scale.
const path = require('path');
const local = process.env.LOCALAPPDATA;
process.env.PLAYWRIGHT_BROWSERS_PATH = path.join(local, 'Playwright', 'browsers');
const { chromium } = require(path.join(local, 'Playwright', 'runtime-1.60.0', 'node_modules', 'playwright'));

(async () => {
  const browser = await chromium.launch({ headless: true });
  const page = await browser.newPage({ viewport: { width: 1366, height: 736 } });
  const here = __dirname;
  await page.goto(
    `file:///${path.join(here, 'index.html').replace(/\\/g, '/')}?theme=light&w=1366&h=736&ts=2&bare=1`,
  );
  await page.evaluate(() => document.fonts.ready);
  const out = await page.evaluate(() => {
    const pick = (sel) => {
      const el = document.querySelector(sel);
      if (!el) return null;
      const r = el.getBoundingClientRect();
      const cs = getComputedStyle(el);
      return {
        rect: [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)],
        scrollH: el.scrollHeight,
        clientH: el.clientHeight,
        overflowY: cs.overflowY,
        flexShrink: cs.flexShrink,
        minH: cs.minHeight,
      };
    };
    const nameRow = [...document.querySelectorAll('.index-row')].find((row) =>
      row.textContent.includes('فیزیک'),
    );
    const nr = nameRow?.getBoundingClientRect();
    const foot = document.querySelector('.index-foot');
    const fr = foot?.getBoundingClientRect();
    const footLabel = [...(foot?.querySelectorAll('span') || [])].find((s) =>
      s.textContent.includes('جمع مطالعه'),
    );
    const flr = footLabel?.getBoundingClientRect();
    return {
      index: pick('.index'),
      list: pick('.index-list'),
      foot: pick('.index-foot'),
      nameRowRect: nr ? [Math.round(nr.left), Math.round(nr.top), Math.round(nr.width), Math.round(nr.height)] : null,
      footLabelRect: flr ? [Math.round(flr.left), Math.round(flr.top), Math.round(flr.width), Math.round(flr.height)] : null,
      bodyRow: pick('.body-row'),
    };
  });
  console.log(JSON.stringify(out, null, 1));
  await browser.close();
})();
