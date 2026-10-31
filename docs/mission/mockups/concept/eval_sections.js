// Section-by-section screenshots of the Statistics concept, Light and Dark
// (CONCEPT_REPORT.md section C). Each band is scrolled into view and captured
// at the reference 1366×736 viewport on the standalone Playwright Chromium.
// Usage: node eval_sections.js
'use strict';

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
const fs = require('fs');

// [file tag, selector to scroll to, upward offset px]
const SECTIONS = [
  ['01-header-summary', '.control-bar', 210],
  ['02-main-charts', '#b4', 60],
  ['03-heatmap', '.heatweeks', 60],
  ['04-forecast', '.fan', 170],
  ['05-radar', '.radar', 60],
  ['06-lesson-table', '.ledger-table', 60],
  ['07-supplementary', '#b6', 40],
];

(async () => {
  fs.mkdirSync(path.join(HERE, 'shots'), { recursive: true });
  const browser = await chromium.launch({ headless: true });
  for (const theme of ['light', 'dark']) {
    const page = await browser.newPage({ viewport: { width: 1366, height: 736 } });
    await page.goto(
      `file:///${path.join(HERE, 'index.html').replace(/\\/g, '/')}?theme=${theme}&w=1366&h=736&ts=1&bare=1`,
    );
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(120);
    for (const [tag, selector, offset] of SECTIONS) {
      await page.evaluate(
        ({ sel, off }) => {
          const el = document.querySelector(sel);
          el.scrollIntoView({ block: 'start' });
          document.querySelector('.sheet').scrollTop -= off;
        },
        { sel: selector, off: offset },
      );
      await page.waitForTimeout(70);
      await page.screenshot({
        path: path.join(HERE, 'shots', `concept-${theme}-${tag}.png`),
      });
    }
    await page.close();
    console.log(`${theme}: ${SECTIONS.length} section shots`);
  }
  await browser.close();
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
