// Playwright evaluation of the Statistics concept (DECISION_LOG.md Q7 matrix).
//
// Uses the user's standalone Playwright runtime (%LOCALAPPDATA%\Playwright)
// with its own Chromium headless shell — never a system browser (Edge is
// deliberately removed from this machine and must not run). For every
// viewport in the evaluation matrix it measures real layout — horizontal
// overflow at the page and per-element level (including children visually
// clipped by the frame's overflow:hidden), internal vertical scroll, and
// content height — then switches every range pill and re-checks, per Q6/Q10.
// Screenshots land in concept/shots/.
//
// Usage: node eval_concept.js
'use strict';

const fs = require('fs');
const path = require('path');

const local = process.env.LOCALAPPDATA;
if (!local) throw new Error('LOCALAPPDATA is not defined');
process.env.PLAYWRIGHT_BROWSERS_PATH = path.join(local, 'Playwright', 'browsers');
const { chromium } = require(path.join(
  local,
  'Playwright',
  'runtime-1.60.0',
  'node_modules',
  'playwright',
));

const HERE = __dirname;
const SHOTS = path.join(HERE, 'shots');
const INDEX = 'file:///' + path.join(HERE, 'index.html').replace(/\\/g, '/');

const CASES = [
  { w: 900, h: 640, ts: 1 },
  { w: 1000, h: 700, ts: 1 },
  { w: 1366, h: 736, ts: 1 },
  { w: 1920, h: 1080, ts: 1 },
  { w: 1366, h: 736, ts: 1.5 },
  { w: 1366, h: 736, ts: 2 },
];

(async () => {
  fs.mkdirSync(SHOTS, { recursive: true });
  const browser = await chromium.launch({ headless: true });
  const report = [];

  for (const { w, h, ts } of CASES) {
    const page = await browser.newPage({ viewport: { width: w, height: h } });
    const url = `${INDEX}?theme=light&w=${w}&h=${h}&ts=${ts}&bare=1`;
    await page.goto(url);
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(120);

    const probe = () =>
      page.evaluate(() => {
        const frame = document.querySelector('.frame');
        const fr = frame.getBoundingClientRect();
        const offenders = [];
        for (const el of frame.querySelectorAll('.doc *')) {
          const r = el.getBoundingClientRect();
          if (r.width === 0 || r.height === 0) continue;
          if (r.right > fr.right + 1 || r.left < fr.left - 1) {
            offenders.push(
              `${el.tagName.toLowerCase()}.${String(el.className).split(' ')[0]} «${(el.textContent || '').trim().slice(0, 24)}»`,
            );
          }
        }
        const sheet = document.querySelector('.sheet');
        const doc = document.querySelector('.doc');
        const heatRows = document.querySelectorAll('.heat-row').length;
        return {
          pageOverflowX: document.documentElement.scrollWidth > window.innerWidth + 1,
          frameOverflowX: frame.scrollWidth > frame.clientWidth + 1,
          clippedElements: [...new Set(offenders)].slice(0, 6),
          sheetInternalScroll: sheet ? sheet.scrollHeight - sheet.clientHeight : null,
          docContentHeight: doc ? doc.scrollHeight : null,
          heatRows,
          radarLabels: document.querySelectorAll('.radar-label').length,
          disclosures: document.querySelectorAll('details.data').length,
        };
      });

    // Q6 expectations: the calendar must actually re-scope per range.
    const expectedRows = { 7: 1, 28: 4, 90: 13, all: 26 };

    const at = (label, rangeKey) =>
      probe().then((data) => ({
        label,
        ...data,
        heatRowsOk: rangeKey ? data.heatRows === expectedRows[rangeKey] : true,
      }));

    const result = { case: `${w}x${h} @${ts * 100}%`, checks: [] };
    result.checks.push(await at('بازه ۹۰', 90));

    if (w === 1366 && ts === 1) {
      for (const [label, pill, rangeKey, shot] of [
        ['بازه ۷', '[data-range="7"]', 7, 'range7'],
        ['بازه ۲۸', '[data-range="28"]', 28, 'range28'],
        ['بازه کل', '[data-range="all"]', 'all', 'rangeAll'],
      ]) {
        await page.click(pill);
        await page.waitForTimeout(100);
        result.checks.push(await at(label, rangeKey));
        await page.screenshot({ path: path.join(SHOTS, `concept-1366x736-${shot}.png`) });
      }
      await page.click('[data-range="90"]');
      await page.waitForTimeout(100);
    }

    const file = `concept-${w}x${h}-ts${String(ts).replace('.', '_')}.png`;
    await page.screenshot({ path: path.join(SHOTS, file) });
    result.shot = file;
    report.push(result);
    await page.close();
  }

  await browser.close();
  fs.writeFileSync(path.join(HERE, 'eval_report.json'), JSON.stringify(report, null, 2));

  let failures = 0;
  for (const result of report) {
    for (const check of result.checks) {
      const bad =
        check.pageOverflowX ||
        check.frameOverflowX ||
        check.heatRowsOk === false ||
        (check.clippedElements && check.clippedElements.length > 0);
      if (bad) failures += 1;
      console.log(
        `${bad ? 'FAIL' : ' ok '} ${result.case} [${check.label}] heatRows=${check.heatRows}${check.heatRowsOk === false ? '(expected mismatch)' : ''} radar=${check.radarLabels} disclosures=${check.disclosures} sheetScroll=${check.sheetInternalScroll} docH=${check.docContentHeight}${bad ? ' offenders=' + JSON.stringify(check.clippedElements) : ''}`,
      );
    }
  }
  console.log(failures === 0 ? 'ALL LAYOUT CHECKS PASSED' : `${failures} CHECK(S) FAILED`);
  process.exit(failures === 0 ? 0 : 1);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
