// One-off debug: what widens the page at 900x640@200%?
const path = require('path');
const local = process.env.LOCALAPPDATA;
process.env.PLAYWRIGHT_BROWSERS_PATH = path.join(local, 'Playwright', 'browsers');
const { chromium } = require(path.join(local, 'Playwright', 'runtime-1.60.0', 'node_modules', 'playwright'));

(async () => {
  const browser = await chromium.launch({ headless: true });
  const page = await browser.newPage({ viewport: { width: 900, height: 640 } });
  const here = __dirname;
  await page.goto(
    `file:///${path.join(here, 'index.html').replace(/\\/g, '/')}?theme=light&w=900&h=640&ts=2&bare=1`,
  );
  await page.evaluate(() => document.fonts.ready);
  const out = await page.evaluate(() => {
    const doc = document.documentElement;
    const offenders = [];
    const clips = (el) => {
      for (let p = el.parentElement; p; p = p.parentElement) {
        const cs = getComputedStyle(p);
        if (cs.overflowX !== 'visible' || cs.overflowY !== 'visible') return true;
      }
      return false;
    };
    for (const el of document.querySelectorAll('body *')) {
      const r = el.getBoundingClientRect();
      if (r.right > 901 && !clips(el)) {
        offenders.push(
          `${el.tagName.toLowerCase()}.${String(el.className).split(' ')[0]} right=${Math.round(r.right)} w=${Math.round(r.width)} «${(el.textContent || '').trim().slice(0, 18)}»`,
        );
      }
    }
    const index = document.querySelector('.index');
    const value = document.querySelector('.index-value');
    const cs = index ? getComputedStyle(index) : null;
    return {
      docScrollW: doc.scrollWidth,
      bodyScrollW: document.body.scrollWidth,
      frameRight: Math.round(document.querySelector('.frame').getBoundingClientRect().right),
      indexMinWidth: index ? index.getBoundingClientRect().width : null,
      indexValueWidth: value ? Math.round(value.getBoundingClientRect().width) : null,
      offenders: [...new Set(offenders)].slice(0, 8),
    };
  });
  console.log(JSON.stringify(out, null, 1));
  await browser.close();
})();
