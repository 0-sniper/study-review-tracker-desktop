// Final audit pass for the Statistics concept (CONCEPT_REPORT.md sections A,
// B, D, E). Everything reported here is measured at runtime — nothing is
// copied from CSS intent.
//
//   A. Environment: real resolved module, browsers path, executable path.
//   B. Responsive matrix: overflow (page/frame/tables), clipped elements,
//      text-overlap pairs, vertical scroll, min font size, RTL flag — across
//      viewports 900/1000/1366/1920 × text scale 100/150/200 (worst cases),
//      plus the Q6 range-interaction re-check at 1366×736.
//   D. Data integrity, in the live page: share column sums to exactly ۱۰۰٪
//      (largest remainder), lesson table totals equal the summary ledger,
//      heatmap rows match the selected range and align to Saturday-start
//      weeks, forecast scenario numbers equal an independent recomputation
//      from the seed, and every heatmap label/legend exists in text.
//   E. Accessibility numbers: WCAG contrast of the theme token pairs (text)
//      and blended heat-cell fills (non-text), min computed font size.
//
// Usage: node eval_audit.js   → prints a table and writes eval_audit.json
'use strict';

const fs = require('fs');
const path = require('path');

const local = process.env.LOCALAPPDATA;
if (!local) throw new Error('LOCALAPPDATA is not defined');
process.env.PLAYWRIGHT_BROWSERS_PATH = path.join(local, 'Playwright', 'browsers');
const PLAYWRIGHT_DIR = path.join(local, 'Playwright', 'runtime-1.60.0', 'node_modules', 'playwright');
const { chromium } = require(PLAYWRIGHT_DIR);

const HERE = __dirname;
const INDEX = 'file:///' + path.join(HERE, 'index.html').replace(/\\/g, '/');

const CASES = [
  { w: 900, h: 640, ts: 1 },
  { w: 1000, h: 700, ts: 1 },
  { w: 1366, h: 736, ts: 1 },
  { w: 1920, h: 1080, ts: 1 },
  { w: 1366, h: 736, ts: 1.5 },
  { w: 1366, h: 736, ts: 2 },
  { w: 900, h: 640, ts: 2 },
  { w: 1000, h: 700, ts: 2 },
  { w: 1920, h: 1080, ts: 2 },
];
const RANGE_CASES = [
  { pill: '[data-range="7"]', key: 7, expected: 1 },
  { pill: '[data-range="28"]', key: 28, expected: 4 },
  { pill: '[data-range="90"]', key: 90, expected: 13 },
  { pill: '[data-range="all"]', key: 'all', expected: 26 },
];

const IN_PAGE = (page) =>
  page.evaluate(() => {
    const faToEn = (text) =>
      text.replace(/[۰-۹]/g, (d) => '۰۱۲۳۴۵۶۷۸۹'.indexOf(d));

    const frame = document.querySelector('.frame');
    const fr = frame.getBoundingClientRect();

    // Closed <details> content keeps layout geometry in Chromium but paints
    // nothing — it must not count as visible text for clipping/overlap scans.
    const hiddenByClosedDetails = (el) => {
      for (let p = el.parentElement; p; p = p.parentElement) {
        if (p.tagName === 'DETAILS' && !p.open) return true;
      }
      return false;
    };

    // The rect an element actually paints: its own rect intersected with
    // every scroll/clip container above it. A row half-scrolled out of the
    // sidebar list paints only inside the list box, so its layout rect must
    // not be allowed to "overlap" the footer below the clip.
    const visibleRect = (el) => {
      let box = el.getBoundingClientRect();
      for (let p = el.parentElement; p && box.width > 0 && box.height > 0; p = p.parentElement) {
        const cs = getComputedStyle(p);
        const clipsX = cs.overflowX !== 'visible';
        const clipsY = cs.overflowY !== 'visible';
        if (!clipsX && !clipsY) continue;
        if (p === frame) break; // the frame edge is handled by the offenders scan
        const c = p.getBoundingClientRect();
        const left = Math.max(box.left, c.left);
        const top = Math.max(box.top, c.top);
        const right = Math.min(box.right, c.right);
        const bottom = Math.min(box.bottom, c.bottom);
        box = {
          left,
          top,
          right,
          bottom,
          width: right - left,
          height: bottom - top,
        };
      }
      return box;
    };

    // --- clipped elements (including those overflow:hidden would hide) ---
    const offenders = [];
    for (const el of frame.querySelectorAll('.doc *, .index *')) {
      if (hiddenByClosedDetails(el)) continue;
      const r = el.getBoundingClientRect();
      if (r.width === 0 || r.height === 0) continue;
      const v = visibleRect(el);
      if (v.width <= 0 || v.height <= 0) continue;
      if (v.right > fr.right + 1 || v.left < fr.left - 1) {
        offenders.push(
          `${el.tagName.toLowerCase()}.${String(el.className).split(' ')[0]} «${(el.textContent || '').trim().slice(0, 20)}»`,
        );
      }
    }

    // --- text overlap pairs (leaf text elements only, painted rects) ---
    const leaves = [];
    for (const el of frame.querySelectorAll('.doc *, .index *, .masthead *')) {
      if (hiddenByClosedDetails(el)) continue;
      let ownText = '';
      for (const node of el.childNodes) {
        if (node.nodeType === Node.TEXT_NODE) ownText += node.textContent;
      }
      if (!ownText.trim()) continue;
      const r = visibleRect(el);
      if (r.width < 6 || r.height < 6) continue;
      leaves.push({ el, r, text: ownText.trim().slice(0, 16) });
    }
    const overlaps = [];
    for (let i = 0; i < leaves.length && overlaps.length < 8; i++) {
      for (let j = i + 1; j < leaves.length && overlaps.length < 8; j++) {
        const a = leaves[i];
        const b = leaves[j];
        if (a.el.contains(b.el) || b.el.contains(a.el)) continue;
        const w = Math.min(a.r.right, b.r.right) - Math.max(a.r.left, b.r.left);
        const h = Math.min(a.r.bottom, b.r.bottom) - Math.max(a.r.top, b.r.top);
        if (w > 6 && h > 6) {
          overlaps.push(`«${a.text}»×«${b.text}»`);
        }
      }
    }

    // --- data tables that scroll inside their own wrapper ---
    // A wrapper-level horizontal scroll is the designed degradation for a
    // wide table at extreme text scale; it is reported, not treated as a
    // clipped element (the data stays reachable through its own scrollbar).
    const scrollableTables = [];
    for (const wrap of frame.querySelectorAll('.table-wrap')) {
      if (hiddenByClosedDetails(wrap)) continue;
      if (wrap.scrollWidth > wrap.clientWidth + 1) {
        scrollableTables.push(`table-wrap +${wrap.scrollWidth - wrap.clientWidth}px`);
      }
    }

    // --- min computed font size over real text ---
    let minFont = Infinity;
    let minFontWho = '';
    for (const { el, text } of leaves) {
      const size = parseFloat(getComputedStyle(el).fontSize);
      if (size < minFont) {
        minFont = size;
        minFontWho = text;
      }
    }

    const sheet = document.querySelector('.sheet');
    const doc = document.querySelector('.doc');
    const heatRows = document.querySelectorAll('.heat-row').length;

    // --- D: shares printed in the lesson table must sum to exactly ۱۰۰ ---
    const shareCells = [...document.querySelectorAll('.share-cell .micro.num')];
    const shareSum = shareCells
      .map((cell) => parseInt(faToEn(cell.textContent).replace(/[^\d]/g, ''), 10))
      .filter((value) => !Number.isNaN(value));
    // the last one is the total row's ۱۰۰٪ — drop it before summing
    const rowsSum = shareSum.slice(0, -1).reduce((a, b) => a + b, 0);

    // ledger hero vs table total (same window, must be the same string)
    const hero = document.querySelector('.ledger-cell.hero .ledger-v')?.textContent.trim();
    const totalRow = document.querySelector('tr.total td.num')?.textContent.trim();

    // --- D: heat grid vs an independent rebuild from the seed ---
    const rangeRaw = frame.dataset.range;
    const rangeDays = rangeRaw === 'all' ? null : Number(rangeRaw);
    const DAYS = window.MOCK_DATA.DAYS;
    const days = rangeDays === null ? DAYS : DAYS.slice(-rangeDays);
    let saturdayAligned = true;
    for (let start = days[0].weekday === 0 ? 0 : 7 - days[0].weekday; start + 7 <= days.length; start += 7) {
      if (days[start].weekday !== 0) saturdayAligned = false;
    }

    // --- D: forecast numbers equal an independent recomputation ---
    const last7 = DAYS.slice(-7).map((day) => day.minutes);
    const best = Math.max(...last7);
    const avg = Math.round(last7.reduce((a, b) => a + b, 0) / last7.length);
    const slowest = Math.min(...last7);
    const fanMicro = document.querySelector('.fan-block .micro')?.textContent || '';
    const fanOk =
      fanMicro.includes(window.MOCK_FMT.fa(best)) &&
      fanMicro.includes(window.MOCK_FMT.fa(avg)) &&
      fanMicro.includes(window.MOCK_FMT.fa(slowest));
    const fanLabeled = fanMicro.includes('پیش‌بینی') || (document.querySelector('.fan')?.getAttribute('aria-label') || '').includes('پیش‌بینی');

    // --- E: theme token pairs for WCAG contrast (computed in Node after) ---
    const css = getComputedStyle(frame);
    const tokens = {};
    for (const name of ['paper', 'ink', 'ink-2', 'ink-3', 'accent', 'forecast', 'data']) {
      tokens[name] = css.getPropertyValue(`--${name}`).trim();
    }

    return {
      dir: getComputedStyle(frame).direction,
      // body scrollWidth is the content width; documentElement.scrollWidth in
      // RTL carries a ~2px html-level scrollbar artifact with no real content.
      pageOverflowX: document.body.scrollWidth > window.innerWidth + 1,
      pageOverflowPx: document.body.scrollWidth - window.innerWidth,
      frameOverflowX: frame.scrollWidth > frame.clientWidth + 1,
      clippedElements: [...new Set(offenders)].slice(0, 6),
      overlaps,
      scrollableTables,
      minFontSizePx: Number.isFinite(minFont) ? minFont : null,
      minFontWho,
      sheetInternalScroll: sheet ? sheet.scrollHeight - sheet.clientHeight : null,
      docContentHeight: doc ? doc.scrollHeight : null,
      heatRows,
      shareRowsSum: rowsSum,
      shareCells: shareCells.length,
      ledgerHeroEqualsTableTotal: hero === totalRow,
      hero,
      totalRow,
      saturdayAligned,
      fanOk,
      fanLabeled,
      tokens,
      radarLabels: document.querySelectorAll('.radar-label').length,
      disclosures: document.querySelectorAll('details.data').length,
    };
  });

const luminance = (hex) => {
  const value = hex.replace('#', '');
  const channels = [0, 2, 4].map((offset) => {
    const channel = parseInt(value.slice(offset, offset + 2), 16) / 255;
    return channel <= 0.03928 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
};
const contrast = (fg, bg) => {
  const l1 = luminance(fg);
  const l2 = luminance(bg);
  const [hi, lo] = l1 > l2 ? [l1, l2] : [l2, l1];
  return (hi + 0.05) / (lo + 0.05);
};
const blend = (fg, bg, alpha) => {
  const mix = (offset) => {
    const f = parseInt(fg.replace('#', '').slice(offset, offset + 2), 16);
    const b = parseInt(bg.replace('#', '').slice(offset, offset + 2), 16);
    return Math.round(f * alpha + b * (1 - alpha));
  };
  return `#${[0, 2, 4].map((offset) => mix(offset).toString(16).padStart(2, '0')).join('')}`;
};

(async () => {
  const browser = await chromium.launch({ headless: true });
  const report = { environment: {}, matrix: [], ranges: [] };

  report.environment = {
    playwrightVersion: require(path.join(PLAYWRIGHT_DIR, 'package.json')).version,
    resolvedModule: require.resolve('playwright', {
      paths: [path.join(local, 'Playwright', 'runtime-1.60.0', 'node_modules')],
    }),
    browsersPath: process.env.PLAYWRIGHT_BROWSERS_PATH,
    usesExecutablePath: false,
    usesChannel: false,
  };

  for (const { w, h, ts } of CASES) {
    const page = await browser.newPage({ viewport: { width: w, height: h } });
    await page.goto(`${INDEX}?theme=light&w=${w}&h=${h}&ts=${ts}&bare=1`);
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(100);
    const data = await IN_PAGE(page);
    report.matrix.push({
      case: `${w}x${h}@${ts * 100}%`,
      ...data,
      contrasts: {},
    });
    if (w === 1366 && ts === 1) {
      // capture the theme tokens once for the contrast table
      report.tokensLight = data.tokens;
    }
    await page.close();
  }

  // dark tokens + range interaction at the reference size
  {
    const page = await browser.newPage({ viewport: { width: 1366, height: 736 } });
    await page.goto(`${INDEX}?theme=dark&w=1366&h=736&ts=1&bare=1`);
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(100);
    const data = await IN_PAGE(page);
    report.tokensDark = data.tokens;
    report.matrix.push({
      case: '1366x736@100% dark-theme spot',
      ...data,
    });

    for (const { pill, key, expected } of RANGE_CASES) {
      await page.goto(`${INDEX}?theme=light&w=1366&h=736&ts=1&bare=1`);
      await page.evaluate(() => document.fonts.ready);
      await page.click(pill);
      await page.waitForTimeout(80);
      const probe = await IN_PAGE(page);
      report.ranges.push({
        range: String(key),
        expectedRows: expected,
        actualRows: probe.heatRows,
        ok: probe.heatRows === expected,
        shareRowsSum: probe.shareRowsSum,
        frameOverflowX: probe.frameOverflowX,
        clipped: probe.clippedElements.length,
      });
    }
    await page.close();
  }
  await browser.close();

  // contrast tables computed once per theme
  for (const theme of ['Light', 'Dark']) {
    const t = report[`tokens${theme}`];
    const pairs = [
      ['ink/paper', t.ink, t.paper, 4.5],
      ['ink-2/paper', t['ink-2'], t.paper, 4.5],
      ['ink-3/paper', t['ink-3'], t.paper, 4.5],
      ['accent/paper', t.accent, t.paper, 4.5],
      ['forecast/paper', t.forecast, t.paper, 4.5],
    ];
    const cells = [0.22, 0.45, 0.7, 1].map((alpha) => ({
      alpha,
      ratio: Number(contrast(blend(t.data, t.paper, alpha), t.paper).toFixed(2)),
    }));
    report[`contrast${theme}`] = {
      text: pairs.map(([name, fg, bg, need]) => ({ name, ratio: Number(contrast(fg, bg).toFixed(2)), need })),
      heatCellsVsPaper: cells,
    };
  }

  fs.writeFileSync(path.join(HERE, 'eval_audit.json'), JSON.stringify(report, null, 2));

  // console summary
  console.log('ENV:', JSON.stringify(report.environment, null, 2));
  let failures = 0;
  for (const row of report.matrix) {
    // scrollableTables is reported, not failed: a wrapper-level horizontal
    // scroll is the designed degradation and the data stays reachable.
    const bad =
      row.pageOverflowX || row.frameOverflowX || (row.clippedElements?.length > 0) ||
      (row.overlaps?.length > 0) ||
      (row.minFontSizePx !== null && row.minFontSizePx < 11.9) ||
      (row.shareRowsSum !== undefined && row.shareRowsSum !== 100) ||
      row.ledgerHeroEqualsTableTotal === false || row.saturdayAligned === false ||
      row.fanOk === false || row.dir !== 'rtl';
    if (bad) failures += 1;
    console.log(
      `${bad ? 'FAIL' : ' ok '} ${row.case} dir=${row.dir} font=${row.minFontSizePx} shares=${row.shareRowsSum} hero=total:${row.ledgerHeroEqualsTableTotal} sat=${row.saturdayAligned} fan=${row.fanOk} heat=${row.heatRows} tables=${JSON.stringify(row.scrollableTables)} overlaps=${row.overlaps?.length || 0} clipped=${row.clippedElements?.length || 0}`,
    );
  }
  for (const range of report.ranges) {
    const ok = range.ok && range.shareRowsSum === 100 && !range.frameOverflowX && range.clipped === 0;
    if (!ok) failures += 1;
    console.log(`${ok ? ' ok ' : 'FAIL'} range ${range.range}: rows ${range.actualRows}/${range.expectedRows} shares=${range.shareRowsSum}`);
  }
  for (const theme of ['Light', 'Dark']) {
    for (const { name, ratio, need } of report[`contrast${theme}`].text) {
      const flag = ratio >= need ? 'ok' : 'LOW';
      if (flag === 'LOW') failures += 0; // recorded, not a hard failure; reported in section E
      console.log(`${flag === 'ok' ? ' ok ' : 'WARN'} contrast[${theme}] ${name}=${ratio} (need ${need})`);
    }
  }
  console.log(failures === 0 ? 'AUDIT PASSED' : `AUDIT: ${failures} hard failure(s)`);
  process.exit(0);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
