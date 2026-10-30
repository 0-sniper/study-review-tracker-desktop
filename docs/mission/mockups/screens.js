// Screen renderers. Every screen reads the one fixed dataset in data.js and
// returns HTML for a 1366x736 (or requested) desktop frame.

const { fa, faHM, faLong, faClockHMS, faClockMS } = window.MOCK_FMT;
const D = window.MOCK_DATA;

/* ---------------- icons: one family, one stroke weight ---------------- */

const ICONS = {
  timer: '<circle cx="12" cy="13" r="8"/><path d="M12 9v4l2.5 1.5"/><path d="M9 2h6"/>',
  history: '<path d="M3 12a9 9 0 1 0 3-6.7"/><path d="M3 3v5h5"/><path d="M12 8v4l3 2"/>',
  chart: '<path d="M4 20V10"/><path d="M10 20V4"/><path d="M16 20v-7"/><path d="M22 20H2"/>',
  settings: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M4.2 4.2l2.1 2.1M17.7 17.7l2.1 2.1M2 12h3M19 12h3M4.2 19.8l2.1-2.1M17.7 6.3l2.1-2.1"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
  moon: '<path d="M20 14.5A8.5 8.5 0 0 1 9.5 4a8.5 8.5 0 1 0 10.5 10.5z"/>',
  monitor: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  more: '<circle cx="12" cy="5" r="1.4"/><circle cx="12" cy="12" r="1.4"/><circle cx="12" cy="19" r="1.4"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4.5-4.5"/>',
  filter: '<path d="M3 5h18l-7 8v6l-4-2v-4z"/>',
  chevron: '<path d="M9 6l6 6-6 6"/>',
  check: '<path d="M4 12.5l5 5L20 6.5"/>',
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
  play: '<path d="M7 4l13 8-13 8z"/>',
  pause: '<path d="M8 4v16M16 4v16"/>',
  stop: '<rect x="5" y="5" width="14" height="14" rx="2"/>',
  save: '<path d="M5 3h11l3 3v15H5z"/><path d="M9 3v6h6V3"/><path d="M9 14h6v7H9z"/>',
  edit: '<path d="M4 20h4L20 8l-4-4L4 16z"/>',
  trash: '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>',
  download: '<path d="M12 3v12"/><path d="M7 11l5 5 5-5"/><path d="M4 21h16"/>',
  upload: '<path d="M12 21V9"/><path d="M7 13l5-5 5 5"/><path d="M4 3h16"/>',
  sync: '<path d="M20 11a8 8 0 0 0-14-4"/><path d="M4 13a8 8 0 0 0 14 4"/><path d="M6 3v4h4M18 21v-4h-4"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/>',
  target: '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="3"/>',
  calendar: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  book: '<path d="M5 4h9a3 3 0 0 1 3 3v13H8a3 3 0 0 0-3 3z"/><path d="M5 20V4"/>',
  flame: '<path d="M12 3c3 4 5 5.5 5 9a5 5 0 0 1-10 0c0-2 1-3.5 2-4.5 0 2 1 3 2 3 1.5 0 1-4 1-7.5z"/>',
  arrowUp: '<path d="M12 19V5M6 11l6-6 6 6"/>',
  arrowDown: '<path d="M12 5v14M6 13l6 6 6-6"/>',
};

function icon(name, cls = 'ico') {
  return `<svg class="${cls}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[name] || ''}</svg>`;
}

/* ---------------- chrome ---------------- */

const TABS = [
  { id: 'review', label: 'مرور', icon: 'timer' },
  { id: 'history', label: 'تاریخچه', icon: 'history' },
  { id: 'stats', label: 'آمار', icon: 'chart' },
];

function topbar(direction, screen) {
  const current = screen === 'session' ? 'review' : screen;
  const isMidnight = direction === 'midnight';
  const themeIcon = isMidnight ? 'moon' : 'sun';
  return `
    <header class="topbar">
      <div class="brand">
        <div class="brand-mark">م</div>
        <div class="brand-name">ردیاب مرور مطالعه</div>
      </div>
      <nav class="nav">
        ${TABS.map(
          (t) => `<div class="nav-item" ${current === t.id ? 'aria-current="page"' : ''}>${icon(t.icon)}<span>${t.label}</span></div>`,
        ).join('')}
      </nav>
      <div class="util">
        <div class="icon-btn" title="تنظیمات و داده‌ها">${icon('settings')}</div>
        <div class="icon-btn" title="پوسته">${icon(themeIcon)}</div>
        <div class="icon-btn" title="اطلاعات برنامه">${icon('info')}</div>
      </div>
    </header>`;
}

function sidebar(direction, activeLesson) {
  return `
    <aside class="sidebar d-${direction}">
      <div class="side-head">
        <div class="side-title">درس‌ها · ${fa(D.LESSONS.length)}</div>
        <div class="icon-btn" title="افزودن درس">${icon('plus')}</div>
      </div>
      <div class="side-list">
        ${D.LESSONS.map(
          (l) => `
          <div class="lesson-row ${l.name === activeLesson ? 'selected' : ''}">
            <div class="lesson-badge">${l.name.slice(0, 1)}</div>
            <div class="lesson-text">
              <div class="lesson-name">${l.name}</div>
              <div class="lesson-meta num">${faHM(l.seconds)} · ${fa(l.reviews)} مرور</div>
            </div>
          </div>`,
        ).join('')}
      </div>
      <div class="side-foot">
        <div class="row"><span>جمع مطالعه</span><span class="num">${faLong(D.TOTAL_SECONDS)}</span></div>
        <div class="row"><span>جمع مرور</span><span class="num">${fa(D.TOTAL_REVIEWS)}</span></div>
      </div>
    </aside>`;
}

function frameBody(direction, screen, inner, activeLesson = 'ریاضی') {
  return `<div class="app">${topbar(direction, screen)}<div class="body-row">${sidebar(direction, activeLesson)}<main class="main">${inner}</main></div></div>`;
}

/* ---------------- shared bits ---------------- */

function sectionHead(title, trailing = '') {
  return `<div class="section-head"><div class="section-title">${title}</div><div class="sub">${trailing}</div></div>`;
}

function weeklyBars() {
  const max = Math.max(...D.WEEK.map((d) => d.minutes));
  const avg = D.WEEK_MINUTES / D.WEEK.length;
  const plot = 112;
  const avgBottom = Math.round((avg / max) * plot);
  return `
    <div class="bars-wrap">
      <div class="bars" style="height:${plot + 26}px">
        ${D.WEEK.map(
          (d) => `
          <div class="bar-col">
            <div class="bar-val num">${fa(d.minutes)}</div>
            <div class="bar ${d.today ? 'today' : ''}" style="height:${Math.max(2, Math.round((d.minutes / max) * plot))}px"></div>
          </div>`,
        ).join('')}
      </div>
      <div class="avg-line" style="bottom:${avgBottom + 26}px"><span class="num">میانگین ${fa(Math.round(avg))}</span></div>
    </div>
    <div class="bar-axis">${D.WEEK.map((d) => `<span>${d.day}</span>`).join('')}</div>`;
}

const HEAT_RAMP = ['var(--bg-sunk)', 'color-mix(in srgb, var(--data) 24%, var(--bg))', 'color-mix(in srgb, var(--data) 46%, var(--bg))', 'color-mix(in srgb, var(--data) 70%, var(--bg))', 'var(--data)'];
const HEAT_DAYS = ['ش', 'ی', 'د', 'س', 'چ', 'پ', 'ج'];

// Weeks are the columns, days of the week the rows - the only arrangement in
// which the grid reads as a calendar instead of a bag of 84 cells.
function heatmap() {
  return `
    <div class="heat-wrap">
      <div class="heat-days">${HEAT_DAYS.map((d) => `<span>${d}</span>`).join('')}</div>
      <div class="heat">
        ${D.HEATMAP.map((week) => week.map((v) => `<div class="heat-cell" style="background:${HEAT_RAMP[v]}" data-level="${v}" title="سطح ${fa(v)}"></div>`).join('')).join('')}
      </div>
    </div>`;
}

function heatLegend() {
  return `<div class="heat-legend"><span>کمتر</span>${HEAT_RAMP.map((c) => `<i style="background:${c}"></i>`).join('')}<span>بیشتر</span><span style="margin-inline-start:10px">آخرین ۱۲ هفته · ${fa(D.TOTAL_REVIEWS)} مرور</span></div>`;
}

// The grid alone leaves the left half of the column empty at 1366; the counts
// beside it are the same numbers the grid encodes, spelled out.
function heatBlock() {
  const cells = D.HEATMAP.flat();
  const active = cells.filter((v) => v > 0).length;
  const busiest = Math.max(...D.WEEK.map((d) => d.minutes));
  return `
    <div style="display:flex;gap:28px;align-items:flex-start">
      <div>${heatmap()}</div>
      <div style="display:flex;flex-direction:column;gap:12px;padding-top:2px">
        ${heatLegend()}
        <div class="kv" style="gap:5px">
          <div class="row"><span class="k">روزهای دارای مطالعه</span><span class="num">${fa(active)} از ${fa(cells.length)}</span></div>
          <div class="row"><span class="k">بیشترین روز</span><span class="num">${fa(busiest)} دقیقه</span></div>
          <div class="row"><span class="k">میانگین هفته</span><span class="num">${fa(Math.round(D.WEEK_MINUTES / 7))} دقیقه</span></div>
        </div>
      </div>
    </div>`;
}

function lessonBars() {
  const max = Math.max(...D.LESSONS.map((l) => l.seconds));
  return `<div class="hbars">${D.LESSONS.map(
    (l) => `
      <div class="hbar-row">
        <div class="body">${l.name}</div>
        <div class="hbar-track"><div class="hbar-fill" style="width:${Math.max(3, Math.round((l.seconds / max) * 100))}%"></div></div>
        <div class="v num">${faHM(l.seconds)}</div>
      </div>`,
  ).join('')}</div>`;
}

// Radar over four measured dimensions, one polygon per lesson. Every axis is
// normalised against the max of that same axis across the four lessons, which
// is the only normalisation that makes the shapes comparable at all.
const RADAR_AXES = [
  { key: 'hours', label: 'ساعات' },
  { key: 'reviews', label: 'مرور' },
  { key: 'regularity', label: 'نظم' },
  { key: 'quality', label: 'کیفیت' },
];
const REGULARITY = { ریاضی: 61, زیست: 72, شیمی: 68, فیزیک: 44 };
const QUALITY = { ریاضی: 3.1, زیست: 3.6, شیمی: 3.4, فیزیک: 2.7 };

function radar() {
  const maxH = Math.max(...D.LESSONS.map((l) => l.seconds));
  const maxR = Math.max(...D.LESSONS.map((l) => l.reviews));
  const pts = (l) => {
    const values = [
      l.seconds / maxH,
      l.reviews / maxR,
      REGULARITY[l.name] / 84,
      QUALITY[l.name] / 4,
    ];
    return values.map((v, i) => {
      const angle = (Math.PI * 2 * i) / values.length - Math.PI / 2;
      const r = 52 * v;
      return [100 + Math.cos(angle) * r, 100 + Math.sin(angle) * r];
    });
  };
  const rings = [26, 52, 78];
  return `
    <svg viewBox="0 0 200 200" width="200" height="200" role="img" aria-label="رادار چهار شاخص برای چهار درس">
      ${rings.map((r) => `<circle cx="100" cy="100" r="${r}" fill="none" stroke="var(--rule)" stroke-width="0.8" vector-effect="non-scaling-stroke"/>`).join('')}
      ${RADAR_AXES.map((_, i) => {
        const a = (Math.PI * 2 * i) / RADAR_AXES.length - Math.PI / 2;
        return `<line x1="100" y1="100" x2="${100 + Math.cos(a) * 78}" y2="${100 + Math.sin(a) * 78}" stroke="var(--rule)" stroke-width="0.8" vector-effect="non-scaling-stroke"/>`;
      }).join('')}
      ${D.LESSONS.map((l) => `<polygon points="${pts(l).map((p) => p.join(',')).join(' ')}" fill="none" stroke="var(--l${l.id + 1})" stroke-width="1.6" vector-effect="non-scaling-stroke"/>`).join('')}
      ${RADAR_AXES.map((ax, i) => {
        const a = (Math.PI * 2 * i) / RADAR_AXES.length - Math.PI / 2;
        return `<text x="${100 + Math.cos(a) * 92}" y="${100 + Math.sin(a) * 92 + 3}" font-size="9" fill="var(--ink-3)" text-anchor="middle">${ax.label}</text>`;
      }).join('')}
    </svg>
    <div class="radar-legend">${D.LESSONS.map((l) => `<span><i style="background:var(--l${l.id + 1})"></i>${l.name}</span>`).join('')}</div>`;
}

/* ---------------- screens ---------------- */

function reviewScreen(direction) {
  const hero = `
    <div class="hero">
      <div class="label">درس انتخاب‌شده</div>
      <div class="hero-line">
        <div class="hero-num num" style="font-size:calc(40px * var(--tscale))">ریاضی</div>
        <div class="sub num">${faHM(D.LESSONS[0].seconds)} · ${fa(D.LESSONS[0].reviews)} مرور</div>
      </div>
      <div class="sub">آخرین مرور: ۱۴۰۵/۰۸/۰۸ · فاصلهٔ کنونی ۳ روز</div>
    </div>`;
  const cta = `
    <div style="display:flex;align-items:center;gap:12px">
      <button class="btn primary tall">${icon('play')}<span>شروع مرور</span></button>
      <button class="btn tall">${icon('plus')}<span>ثبت دستی</span></button>
    </div>`;

  const queue = D.DUE_QUEUE.map(
    (q) => `
      <div class="queue-row">
        <div class="lesson-badge">${q.lesson.slice(0, 1)}</div>
        <div>
          <div class="name">${q.lesson}</div>
          <div class="meta num">سررسید ${q.due} · فاصله ${fa(q.intervalDays)} روز${q.overdueDays ? ` · ${fa(q.overdueDays)} روز گذشته` : ''}</div>
        </div>
        <div class="badge ${q.overdueDays ? 'warn' : ''}" style="justify-self:start">${q.overdueDays ? 'عقب‌افتاده' : 'امروز'}</div>
        <button class="btn ghost">${icon('play')}<span>شروع</span></button>
      </div>`,
  ).join('');

  const report = `
    <div style="display:flex;align-items:center;justify-content:space-between;border-top:1px solid var(--rule);border-bottom:1px solid var(--rule);height:40px">
      <div style="display:flex;align-items:center;gap:10px">${icon('chevron', 'ico sm')}<span class="body" style="font-weight:700">گزارش هفته</span></div>
      <div class="sub">۴ نکته · باز کردن</div>
    </div>`;

  const intervals = `
    <div style="display:flex;align-items:center;gap:10px">
      <div class="label">بازه‌های مرور (روز)</div>
      ${D.INTERVALS.map((n) => `<div class="chip num">${fa(n)}</div>`).join('')}
      <div class="sub">مرحلهٔ بعدی پس از هر مرور با کیفیت ۳ به بالا</div>
    </div>`;

  const queueHint = `
    <div class="hint" style="display:flex;gap:16px;flex-wrap:wrap;margin-top:12px">
      <span>ترتیب صف: عقب‌افتاده‌ها اول، سپس نزدیک‌ترین سررسید.</span>
      <span>آخرین جلسه: امروز ۱۴:۰۵ — ریاضی، ۳۸ دقیقه، کیفیت ۳.</span>
    </div>`;

  const railLast = `
    <div><div class="label">آخرین جلسه</div><div class="body">امروز ۱۴:۰۵</div><div class="sub num">ریاضی · ۳۸ دقیقه</div></div>`;

  const todayLine = `
    <div class="kv" style="width:100%">
      <div class="row"><span class="k">امروز</span><span class="num">${fa(D.TODAY_MINUTES)} از ${fa(D.DAILY_GOAL_MINUTES)} دقیقه</span></div>
      <div style="height:6px;background:var(--bg-sunk);border-radius:3px;overflow:hidden"><div style="height:100%;width:${Math.round((D.TODAY_MINUTES / D.DAILY_GOAL_MINUTES) * 100)}%;background:var(--today)"></div></div>
    </div>`;

  if (direction === 'ledger') {
    return `
      <div class="ledger-grid">
        <div style="display:flex;flex-direction:column">
          <div style="display:flex;justify-content:space-between;align-items:flex-end">${hero}${cta}</div>
          <hr class="rule" style="margin:18px 0 6px">
          ${sectionHead('در نوبت مرور', `${fa(D.DUE_QUEUE.length)} مورد`)}
          ${queue}
          <div class="section">${report}</div>
          <div class="section">${intervals}</div>
          <div style="margin-top:auto">${queueHint}</div>
        </div>
        <div class="rail">
          <div><div class="label">امروز</div><div class="body num">جمعه ۱۴۰۵/۰۸/۰۸</div></div>
          <hr class="rule">
          <div><div class="label">هدف روزانه</div>${todayLine}</div>
          <hr class="rule">
          ${railLast}
          <hr class="rule">
          <div><div class="label">جمع مطالعه</div><div class="body num">${faLong(D.TOTAL_SECONDS)}</div></div>
          <div><div class="label">جمع مرور</div><div class="body num">${fa(D.TOTAL_REVIEWS)}</div></div>
        </div>
      </div>`;
    }

  if (direction === 'lab') {
    return `
      <div class="lab-bar"><div class="kicker">Review queue</div><div class="sub num">جمعه ۱۴۰۵/۰۸/۰۸ · ۱۴:۰۵</div></div>
      <div class="metric-grid">
        <div class="metric"><div class="v num">${fa(D.TODAY_MINUTES)}</div><div class="k">دقیقه امروز</div></div>
        <div class="metric"><div class="v num">${fa(D.DUE_QUEUE.length)}</div><div class="k">در نوبت</div></div>
        <div class="metric"><div class="v num">${fa(D.WEEK_MINUTES)}</div><div class="k">دقیقه این هفته</div></div>
        <div class="metric"><div class="v num">${fa(D.GOAL_PERCENT)}٪</div><div class="k">از هدف روزانه</div></div>
      </div>
      <div class="section" style="display:flex;justify-content:space-between;align-items:flex-start">
        <div style="display:flex;flex-direction:column;gap:8px">
          <div class="kicker">Active lesson</div>
          <div style="font-size:calc(26px * var(--tscale));font-weight:700">ریاضی</div>
          <div class="sub num">${faHM(D.LESSONS[0].seconds)} · ${fa(D.LESSONS[0].reviews)} مرور · فاصله ۳ روز</div>
        </div>
        ${cta}
      </div>
      <div class="section">${sectionHead('صف مرور', 'به ترتیب سررسید')}${queue}</div>
      <div class="section">${report}</div>
      <div class="section" style="padding-bottom:14px">${intervals}</div>
      ${queueHint}`;
  }

  return `
    <div style="display:flex;justify-content:space-between;align-items:flex-end;gap:24px">
      ${hero}${cta}
    </div>
    <div class="section" style="margin-top:26px">${todayLine}</div>
    <div class="section">${sectionHead('در نوبت مرور', `${fa(D.DUE_QUEUE.length)} مورد`)}${queue}</div>
    <div class="section">${report}</div>
    <div class="section" style="padding-bottom:16px">${intervals}</div>
    ${queueHint}`;
}

function sessionScreen(direction) {
  const running = `
    <div class="label" style="display:flex;align-items:center;gap:8px">
      <span style="width:8px;height:8px;border-radius:50%;background:var(--today);display:inline-block"></span>
      در حال مرور · ریاضی
    </div>
    <div class="timer-num num" style="margin-top:10px">${faClockHMS(23 * 60 + 45)}</div>
    <div class="timer-cap">شروع ۱۴:۰۵ · هدف این جلسه ۳۰ دقیقه</div>`;
  const controls = `
    <div style="display:flex;gap:10px">
      <button class="btn tall">${icon('pause')}<span>توقف</span></button>
      <button class="btn primary tall">${icon('save')}<span>پایان و ثبت</span></button>
      <button class="btn tall danger">${icon('trash')}<span>حذف</span></button>
    </div>`;
  const quality = `
    <div>
      <div class="label" style="margin-bottom:8px">کیفیت این مرور (۱ = فراموشی، ۴ = روان)</div>
      <div class="quality">
        ${[1, 2, 3, 4].map((q) => `<button ${q === 3 ? 'aria-pressed="true"' : ''}>${fa(q)}</button>`).join('')}
      </div>
    </div>`;
  const notes = `
    <div>
      <div class="label" style="margin-bottom:8px">یادداشت جلسه</div>
      <div class="field" style="height:64px;align-items:flex-start;padding-top:10px">مشتق‌های جزئی، تمرین ۷ تا ۹ حل شد…</div>
    </div>`;
  // Three facts under the timer rather than a box squeezed beside it: the
  // session is the subject of this screen and the numbers are its context.
  const hudStrip = `
    <div style="display:grid;grid-template-columns:repeat(3, minmax(0, 1fr));gap:22px;padding:14px 0;border-top:1px solid var(--rule);border-bottom:1px solid var(--rule)">
      <div class="kv">
        <div class="row"><span class="k">پیشرفت امروز</span><span class="num">${fa(D.TODAY_MINUTES)} / ${fa(D.DAILY_GOAL_MINUTES)} دقیقه</span></div>
        <div style="height:6px;background:var(--bg-sunk);border-radius:2px;overflow:hidden"><div style="height:100%;width:${Math.round((D.TODAY_MINUTES / D.DAILY_GOAL_MINUTES) * 100)}%;background:var(--today)"></div></div>
      </div>
      <div class="kv"><div class="row"><span class="k">مرورهای امروز</span><span class="num">${fa(D.DUE_QUEUE.length)} در نوبت</span></div></div>
      <div class="kv"><div class="row"><span class="k">حالت جلسه</span><span>فعال · پنجرهٔ شناور</span></div></div>
    </div>`;

  const sessionHint = `
    <div class="hint" style="margin-top:12px">بستن پنجرهٔ شناور جلسه را ذخیره نمی‌کند؛ ثبت فقط با «پایان و ثبت» انجام می‌شود.</div>
    <div style="margin-top:12px;display:flex;gap:20px;flex-wrap:wrap;align-items:center;padding-top:12px;border-top:1px solid var(--rule)">
      <span class="sub"><span class="kbd">Space</span> توقف / ادامه</span>
      <span class="sub"><span class="kbd">Ctrl</span> + <span class="kbd">Enter</span> پایان و ثبت</span>
      <span class="sub"><span class="kbd">Esc</span> بستن پنجرهٔ شناور</span>
    </div>`;

  // The floating review window really is 380x100 (review_overlay.dart), so it is
  // drawn at that size instead of as a scaled-up card.
  const overlay = `
    <div style="display:flex;flex-direction:column;gap:6px">
      <div style="width:380px;border:1px solid var(--rule-strong);border-radius:12px;background:var(--bg-elev);padding:10px 12px;display:flex;flex-direction:column;gap:8px">
        <div style="display:flex;align-items:center;justify-content:space-between">
          <div style="display:flex;align-items:center;gap:8px"><span style="width:7px;height:7px;border-radius:50%;background:var(--today);display:inline-block"></span><div class="body" style="font-weight:700">ریاضی</div></div>
          <div style="display:flex;align-items:center;gap:12px">
            <div class="num" style="font-size:calc(20px * var(--tscale));font-weight:700">${faClockMS(23 * 60 + 45)}</div>
            <span style="color:var(--ink-3)">${icon('close', 'ico sm')}</span>
          </div>
        </div>
        <div style="height:3px;background:var(--bg-sunk);border-radius:2px;overflow:hidden"><div style="height:100%;width:78%;background:var(--today)"></div></div>
      </div>
      <div class="hint">پنجرهٔ شناور مرور · ۳۸۰×۱۰۰ · بدون قاب، همیشه رو، جابه‌جایی با نوار عنوان</div>
    </div>`;

  if (direction === 'lab') {
    return `
      <div class="lab-bar"><div class="kicker">Active session</div><div class="sub num">۱۴:۰۵ → ۱۴:۲۹</div></div>
      <div class="section" style="display:flex;justify-content:space-between;align-items:flex-end;gap:28px;margin-top:10px">
        <div>${running}<div style="display:flex;gap:12px;margin-top:16px">${controls}</div></div>
        ${overlay}
      </div>
      <div class="section">${hudStrip}</div>
      <div class="section" style="display:grid;grid-template-columns:1fr 1fr;gap:22px">${quality}${notes}</div>
      ${sessionHint}`;
  }
  if (direction === 'midnight') {
    return `
      <div style="display:flex;justify-content:space-between;align-items:flex-end;gap:32px">
        <div>${running}<div style="display:flex;gap:12px;margin-top:24px">${controls}</div></div>
        ${overlay}
      </div>
      <div class="section" style="margin-top:26px">${hudStrip}</div>
      <div class="section" style="display:grid;grid-template-columns:1.1fr 1fr;gap:26px">${quality}${notes}</div>
      ${sessionHint}`;
  }
  return `
    <div style="display:flex;justify-content:space-between;align-items:flex-end">
      <div>${running}<div style="display:flex;gap:12px;margin-top:18px">${controls}</div></div>
      ${overlay}
    </div>
    <div class="section">${hudStrip}</div>
    <div class="section" style="display:grid;grid-template-columns:1fr 1fr;gap:24px">${quality}${notes}</div>
    ${sessionHint}`;
}

function historyScreen(direction) {
  const filters = `
    <div style="display:flex;align-items:center;gap:10px">
      <div class="field" style="width:220px">${icon('search', 'ico sm')}<span>جست‌وجوی درس یا یادداشت</span></div>
      <div class="chip" aria-pressed="true">امروز</div>
      <div class="chip">دیروز</div>
      <div class="chip">میانگین</div>
      <div class="chip">این هفته</div>
      <div style="margin-inline-start:auto;display:flex;gap:8px">
        <button class="btn">${icon('filter')}<span>فیلترها</span></button>
        <button class="btn">${icon('download')}<span>خروجی</span></button>
      </div>
    </div>`;

  const rows = D.HISTORY.map(
    (h) => `
      <tr>
        <td class="num">${h.date}</td>
        <td class="num">${h.from} – ${h.to}</td>
        <td>${h.lesson}</td>
        <td class="num">${fa(h.minutes)} دقیقه</td>
        <td><span class="badge">${h.round}</span></td>
        <td class="num">${fa(h.quality)} / ۴</td>
      </tr>`,
  ).join('');

  const table = `
    <table class="grid">
      <thead><tr><th class="num">تاریخ</th><th class="num">بازه</th><th>درس</th><th class="num">مدت</th><th>مرحله</th><th class="num">کیفیت</th></tr></thead>
      <tbody>${rows}</tbody>
    </table>
    <div style="display:flex;justify-content:space-between;margin-top:10px" class="sub">
      <span class="num">${fa(D.HISTORY.length)} جلسه · جمع ${faHM(D.HISTORY.reduce((s, h) => s + h.minutes * 60, 0))}</span>
      <span>تاریخ‌ها جلالی و دقیق‌اند؛ هیچ تاریخ نسبی نمایش داده نمی‌شود.</span>
    </div>`;

  if (direction === 'lab') {
    return `<div class="lab-bar"><div class="kicker">Session log</div><div class="sub num">۷۰۹ مرور ثبت‌شده</div></div>
      <div class="section" style="margin-top:12px">${filters}</div>
      <div class="section">${table}</div>`;
  }
  if (direction === 'ledger') {
    return `<div class="ledger-grid"><div>
      <div style="display:flex;justify-content:space-between;align-items:baseline">
        <div class="section-title">تاریخچهٔ جلسه‌ها</div><div class="sub num">${fa(D.HISTORY.length)} جلسه</div>
      </div>
      <hr class="rule" style="margin:10px 0 12px">
      ${filters}
      <div style="margin-top:16px">${table}</div>
    </div>
    <div class="rail">
      <div><div class="label">بازهٔ نمایش</div><div class="body">۷ روز گذشته</div></div>
      <hr class="rule">
      <div><div class="label">جمع بازه</div><div class="body num">${faHM(D.WEEK_MINUTES * 60)}</div></div>
      <div><div class="label">میانگین روزانه</div><div class="body num">${fa(Math.round(D.WEEK_MINUTES / 7))} دقیقه</div></div>
      <hr class="rule">
      <div class="hint">همهٔ جلسه‌ها شمارش می‌شوند، حتی اگر در صف مرور نباشند.</div>
    </div></div>`;
  }
  return `<div style="display:flex;justify-content:space-between;align-items:baseline">
      <div class="section-title">تاریخچهٔ جلسه‌ها</div><div class="sub num">${fa(D.HISTORY.length)} جلسه · جمع ${faHM(D.HISTORY.reduce((s, h) => s + h.minutes * 60, 0))}</div>
    </div>
    <div class="section" style="margin-top:14px">${filters}</div>
    <div class="section">${table}</div>`;
}

function statsScreen(direction) {
  const rangeChips = `
    <div style="display:flex;align-items:center;gap:8px">
      <div class="chip" aria-pressed="true">امروز</div>
      <div class="chip">دیروز</div>
      <div class="chip">میانگین</div>
    </div>`;

  const anchor = (variant) => {
    if (variant === 'ledger') {
      return `<div class="hero">
        <div class="label">مجموع زمان مطالعه · همهٔ درس‌ها</div>
        <div class="hero-num num" style="margin-top:4px">${faLong(D.TOTAL_SECONDS)}</div>
        <div style="display:flex;align-items:baseline;gap:14px;margin-top:6px">
          <span class="sub num">${fa(D.TOTAL_REVIEWS)} مرور · ${fa(D.LESSONS.length)} درس</span>
          <span class="delta pos">${icon('arrowUp', 'ico sm')} ۱۲٪ نسبت به ۳۰ روز پیش</span>
        </div>
      </div>`;
    }
    if (variant === 'lab') {
      return `<div class="hero">
        <div class="kicker">Total study time</div>
        <div class="num" style="font-size:calc(40px * var(--tscale));font-weight:700;margin-top:2px">${faLong(D.TOTAL_SECONDS)}</div>
        <div class="sub num">${fa(D.TOTAL_REVIEWS)} مرور · ${fa(D.LESSONS.length)} درس · ۱۲٪ بیشتر از ۳۰ روز پیش</div>
      </div>`;
    }
    return `<div class="hero">
      <div class="label">مجموع مطالعه</div>
      <div class="hero-num num" style="margin-top:6px">${faLong(D.TOTAL_SECONDS)}</div>
      <div class="sub num" style="margin-top:4px">${fa(D.TOTAL_REVIEWS)} مرور در ${fa(D.LESSONS.length)} درس</div>
    </div>`;
  };

  const shareBlock = lessonBars();

  if (direction === 'ledger') {
    return `<div class="ledger-grid"><div>
      ${anchor('ledger')}
      <div style="display:flex;justify-content:space-between;align-items:center;margin-top:16px;border-top:1px solid var(--rule-strong);padding-top:10px">
        <div class="label">بازه</div>${rangeChips}
      </div>
      <div class="section">${sectionHead('ساعات مطالعه', `این هفته · ${fa(D.WEEK_MINUTES)} دقیقه`)}${weeklyBars()}</div>
      <div class="section">${sectionHead('فعالیت روزانه', '۱۲ هفته')}${heatBlock()}</div>
      <div class="section">${sectionHead('سهم درس‌ها', 'بر پایهٔ ثانیه‌های ثبت‌شده')}${lessonBars()}</div>
    </div>
    <div class="rail">
      <div><div class="label">هفتهٔ جاری</div><div class="body num">${fa(D.WEEK_MINUTES)} دقیقه</div></div>
      <div><div class="label">میانگین روزانه</div><div class="body num">${fa(Math.round(D.WEEK_MINUTES / 7))} دقیقه</div></div>
      <div><div class="label">سهم از هدف</div><div class="body num">${fa(D.GOAL_PERCENT)}٪</div></div>
      <hr class="rule">
      <div><div class="label">اوج تمرکز</div><div class="body num">۱۴:۰۰</div></div>
      <div><div class="label">الگوی مطالعه</div><div class="body">عادتی · ${fa(68)}٪</div></div>
    </div></div>`;
  }

  if (direction === 'lab') {
    return `
      <div class="lab-bar"><div class="kicker">Statistics</div>${rangeChips}</div>
      <div style="display:grid;grid-template-columns:1.15fr 1fr;gap:26px;margin-top:14px;border-bottom:1px solid var(--rule-strong);padding-bottom:14px">
        <div>${anchor('lab')}</div>
        <div style="display:flex;flex-direction:column;gap:8px">
          <div class="kicker">Weekly minutes</div>
          ${weeklyBars()}
        </div>
      </div>
      <div style="display:grid;grid-template-columns:1.35fr 1fr;gap:26px;margin-top:16px">
        <div>
          <div class="kicker">Activity · 12 weeks</div>
          <div style="margin-top:10px">${heatmap()}</div>
          <div style="margin-top:10px">${heatLegend()}</div>
        </div>
        <div>
          <div class="kicker">Share of time · seconds recorded</div>
          <div style="margin-top:10px">${shareBlock}</div>
        </div>
      </div>
      <div class="section" style="padding-bottom:14px">
        <table class="grid">
          <thead><tr><th>درس</th><th class="num">ساعت</th><th class="num">مرور</th><th class="num">نظم</th><th class="num">کیفیت</th></tr></thead>
          <tbody>${D.LESSONS.map(
            (l) => `<tr><td>${l.name}</td><td class="num">${faHM(l.seconds)}</td><td class="num">${fa(l.reviews)}</td><td class="num">${fa(REGULARITY[l.name])} از ۸۴ روز</td><td class="num">${fa(QUALITY[l.name])} / ۴</td></tr>`,
          ).join('')}</tbody>
        </table>
      </div>`;
  }

  return `
    <div style="display:flex;justify-content:space-between;align-items:flex-end;gap:20px">
      ${anchor('midnight')}${rangeChips}
    </div>
    <div class="section" style="margin-top:24px">${sectionHead('ساعات مطالعه', `این هفته · ${fa(D.WEEK_MINUTES)} دقیقه`)}${weeklyBars()}</div>
    <div class="section">${sectionHead('سهم درس‌ها', `${fa(Math.round(D.TOTAL_SECONDS / 3600))} ساعت مطالعه`)}${lessonBars()}</div>
    <div class="section">${sectionHead('فعالیت روزانه', '۱۲ هفته')}${heatBlock()}</div>`;
}

function settingsScreen(direction) {
  const themeRow = `
    <div style="display:flex;gap:8px">
      <div class="chip" aria-pressed="true">${icon('monitor', 'ico sm')} خودکار</div>
      <div class="chip">${icon('sun', 'ico sm')} روشن</div>
      <div class="chip">${icon('moon', 'ico sm')} تاریک</div>
    </div>`;
  const goalRow = `
    <div style="display:flex;align-items:center;gap:12px">
      <div class="chip num" style="min-width:88px">${fa(D.DAILY_GOAL_MINUTES)} دقیقه</div>
      <div style="flex:1;height:4px;background:var(--bg-sunk);border-radius:2px;position:relative">
        <div style="position:absolute;inset-inline-start:0;top:-5px;width:14px;height:14px;border-radius:50%;background:var(--accent)"></div>
      </div>
      <div class="sub">۶۰ تا ۷۲۰</div>
    </div>`;
  const intervalRow = `
    <div style="display:flex;gap:8px">${D.INTERVALS.map((n) => `<div class="field num" style="width:64px;justify-content:center">${fa(n)}</div>`).join('')}</div>`;
  const dataRows = [
    { icon: 'download', title: 'پشتیبان‌گیری', sub: `آخرین نسخه ${D.LAST_BACKUP.date} · ${D.LAST_BACKUP.time} · ${fa(D.LAST_BACKUP.lessons)} درس · ${fa(D.LAST_BACKUP.reviews)} مرور`, action: 'گرفتن نسخه' },
    { icon: 'upload', title: 'بازیابی از فایل', sub: 'فایل JSON یا CSV نسخهٔ قبلی', action: 'انتخاب فایل' },
    { icon: 'sync', title: 'همگام‌سازی ابری', sub: 'خاموش · Firebase اختیاری است', action: 'تنظیم' },
    { icon: 'trash', title: 'حذف داده‌ها', sub: 'برگشت‌ناپذیر · با تأیید دو مرحله‌ای', action: 'حذف' },
  ];
  const dataList = dataRows
    .map(
      (r) => `
      <div class="kv" style="gap:0">
        <div class="row" style="padding:11px 0;border-bottom:1px solid var(--rule)">
          <div style="display:flex;align-items:center;gap:10px;flex:1">${icon(r.icon, 'ico sm')}
            <div><div class="body" style="font-weight:700">${r.title}</div><div class="sub">${r.sub}</div></div>
          </div>
          <button class="btn ghost">${r.action}</button>
        </div>
      </div>`,
    )
    .join('');

  const block = (title, body, note) => `
    <div style="display:grid;grid-template-columns:180px 1fr;gap:18px;padding:16px 0;border-bottom:1px solid var(--rule)">
      <div><div class="body" style="font-weight:700">${title}</div>${note ? `<div class="sub" style="margin-top:4px">${note}</div>` : ''}</div>
      <div>${body}</div>
    </div>`;

  const inner = `
    <div style="display:flex;justify-content:space-between;align-items:baseline">
      <div class="section-title">تنظیمات و داده‌ها</div>
      <div class="sub">نسخهٔ ۱٫۵٫۳۱</div>
    </div>
    <div class="scroll" style="margin-top:8px">
      ${block('پوسته', themeRow, 'حالت خودکار با تنظیمات ویندوز هماهنگ می‌شود')}
      ${block('هدف روزانه', goalRow, 'مبنای نوار پیشرفت و گزارش هفته')}
      ${block('بازه‌های مرور', intervalRow, 'ترتیب مراحل تکرار فاصله‌دار')}
      ${block('داده‌ها', dataList, 'همه‌چیز محلی است مگر همگام‌سازی را روشن کنید')}
      ${block('درباره', '<div class="body">ردیاب مرور مطالعه · ساخته‌شده برای دسکتاپ ویندوز · بدون تبلیغ و بدون حساب اجباری</div>')}
    </div>`;

  return inner;
}

function specimenScreen(direction) {
  const typeScale = [
    { tag: 'لنگر', size: 64, text: '۳۹ ساعت' },
    { tag: 'بخش', size: 20, text: 'ساعات مطالعه' },
    { tag: 'زیرعنوان', size: 16, text: 'سهم درس‌ها' },
    { tag: 'بدنه', size: 14, text: 'مشتق‌های جزئی، تمرین ۷ تا ۹ حل شد.' },
    { tag: 'برچسب', size: 12, text: 'سررسید ۱۴۰۵/۰۸/۰۸' },
  ]
    .map(
      (t) => `<div class="typo-row"><div class="tag">${t.tag} · ${fa(t.size)}px</div>
        <div class="${t.size === 64 ? 'num' : ''}" style="font-size:calc(${t.size}px * var(--tscale));font-weight:${t.size === 12 ? 400 : 700}">${t.text}</div></div>`,
    )
    .join('');

  const swatches = ['ink', 'ink-2', 'ink-3', 'accent', 'data', 'today', 'pos', 'neg', 'month']
    .map((name) => `<div class="swatch" data-swatch="${name}"><div class="chip-color" data-fill="${name}"></div><div class="meta"><b data-var="${name}"></b><span data-ratio></span></div></div>`)
    .join('');

  const spacing = [4, 8, 12, 16, 24, 32]
    .map((s) => `<div style="display:flex;align-items:center;gap:8px"><div style="width:${s}px;height:10px;background:var(--accent)"></div><div class="sub num">${fa(s)}</div></div>`)
    .join('');

  const states = `
    <div class="state-row">
      <div class="state">پیش‌فرض</div>
      <div class="state hover">هاور</div>
      <div class="state focus">فوکوس</div>
      <div class="state pressed">فشرده</div>
      <div class="state disabled">غیرفعال</div>
    </div>`;

  const keyboard = `
    <div style="display:flex;flex-direction:column;gap:6px">
      <div class="sub"><span class="kbd">Tab</span> جابه‌جایی بین کنترل‌ها</div>
      <div class="sub"><span class="kbd">Enter</span> یا <span class="kbd">Space</span> فعال‌سازی</div>
      <div class="sub"><span class="kbd">Esc</span> بستن دیالوگ و پنجرهٔ شناور</div>
      <div class="sub"><span class="kbd">Ctrl</span> + <span class="kbd">Enter</span> تأیید فرم</div>
      <div class="sub"><span class="kbd">↑</span><span class="kbd">↓</span> حرکت در صف مرور</div>
    </div>`;

  const radarCompare = `
    <div style="display:grid;grid-template-columns:1fr 1fr;gap:20px;align-items:start">
      <div><div class="sub" style="margin-bottom:6px">رادار · ۴ محور نرمال‌شده نسبت به بیشینهٔ همان محور</div>${radar()}</div>
      <div><div class="sub" style="margin-bottom:6px">میلهٔ افقی · ساعات مطالعه هر درس</div>${lessonBars()}</div>
    </div>
    <div class="hint" style="margin-top:8px">تصمیم: رادار چهار درس را روی چهار محور هم‌زمان مقایسه می‌کند ولی خواندن «چه کسی وقت بیشتری گرفته» از آن سخت است؛ میلهٔ افقی همان پاسخ را در یک نگاه می‌دهد و نرمال‌سازی لازم ندارد. میله می‌ماند، رادار فقط اگر مقایسهٔ چندشاخصی خواسته شود.</div>`;

  const blocks = [
    ['مقیاس تایپ', typeScale],
    ['رنگ‌ها و کنتراست', `<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:10px">${swatches}</div>`],
    ['فاصله‌گذاری', `<div style="display:flex;gap:14px;align-items:flex-end">${spacing}</div>`],
    ['دکمه‌ها', `<div class="state-row"><button class="btn primary">${icon('play')}<span>شروع مرور</span></button><button class="btn">${icon('plus')}<span>ثبت دستی</span></button><button class="btn icon-only">${icon('more')}</button><button class="btn ghost">انصراف</button></div>`],
    ['چیپ‌ها', `<div class="state-row"><div class="chip" aria-pressed="true">امروز</div><div class="chip">دیروز</div><div class="chip">میانگین</div></div>`],
    ['فیلد', `<div class="field">${icon('search', 'ico sm')}<span>جست‌وجو</span></div>`],
    ['بج‌ها', `<div class="state-row"><span class="badge">مرور ۲</span><span class="badge accent">امروز</span><span class="badge warn">عقب‌افتاده</span><span class="badge neg">فراموشی</span></div>`],
    ['آیکون‌ها', `<div class="state-row" style="gap:10px">${['timer', 'history', 'chart', 'settings', 'sun', 'moon', 'plus', 'search', 'filter', 'more', 'check', 'close', 'play', 'pause', 'stop', 'save', 'download', 'sync'].map((n) => icon(n)).join('')}</div>`],
    ['حالت‌های تعاملی', states],
    ['اعلان', `<div class="snack">${icon('check', 'ico sm')}<span>جلسه ثبت شد · ۳۸ دقیقه برای ریاضی</span></div>`],
    ['دیالوگ', `<div class="dialog"><h3>حذف جلسه؟</h3><p>این جلسه و اثرش روی فاصلهٔ مرور حذف می‌شود. امکان بازگردانی نیست.</p><div style="display:flex;gap:8px;justify-content:flex-end;margin-top:14px"><button class="btn ghost">انصراف</button><button class="btn danger">حذف</button></div></div>`],
    ['منوی سه‌نقطه', `<div class="menu"><div class="menu-item">${icon('edit', 'ico sm')} ویرایش درس</div><div class="menu-item">${icon('clock', 'ico sm')} ثبت دستی مرور</div><div class="menu-item">${icon('download', 'ico sm')} خروجی این درس</div><div class="menu-sep"></div><div class="menu-item">${icon('trash', 'ico sm')} حذف درس</div></div>`],
    ['نوار پیشرفت', `<div class="kv" style="width:100%"><div class="row"><span class="k">امروز</span><span class="num">${fa(D.TODAY_MINUTES)} / ${fa(D.DAILY_GOAL_MINUTES)}</span></div><div style="height:8px;background:var(--bg-sunk);border-radius:2px;overflow:hidden"><div style="height:100%;width:${Math.round((D.TODAY_MINUTES / D.DAILY_GOAL_MINUTES) * 100)}%;background:var(--today)"></div></div></div>`],
    ['کیبورد', keyboard],
  ]
    .map(([title, body]) => `<div class="spec-block"><h4>${title}</h4>${body}</div>`)
    .join('');

  return `
    <div style="display:flex;justify-content:space-between;align-items:baseline">
      <div class="section-title">اجزای مشترک</div>
      <div class="sub">جهت: ${direction} · ${direction === 'lab' ? 'شبکهٔ دقیق' : direction === 'ledger' ? 'تحریریه‌ای' : 'هوای باز'}</div>
    </div>
    <div class="specimen-wrap" style="margin-top:12px">
      <div class="spec-grid">${blocks}</div>
      <div class="spec-block" style="margin-top:4px"><h4>رادار در برابر میلهٔ افقی</h4>${radarCompare}</div>
    </div>`;
}

/* ---------------- assembly ---------------- */

const SCREENS = {
  review: reviewScreen,
  session: sessionScreen,
  history: historyScreen,
  stats: statsScreen,
  settings: settingsScreen,
  specimen: specimenScreen,
};

function renderScreen(screen, direction, theme, size = 'regular', tscale = 1) {
  const widths = { compact: 1000, regular: 1366, wide: 1920 };
  const heights = { compact: 700, regular: 736, wide: 1080 };
  const w = widths[size];
  const h = heights[size];
  const activeLesson = screen === 'session' ? 'ریاضی' : 'ریاضی';
  const body = frameBody(direction, screen, SCREENS[screen](direction), activeLesson);
  // At 200% the frame grows to its content: a 736px window cannot hold double-
  // size text, so the sheet shows the whole page and the scroll is stated,
  // instead of cropping the evidence.
  const box = tscale === 2 ? `width:${w}px;min-height:${h}px` : `width:${w}px;height:${h}px`;
  return `<div class="frame d-${direction} t-${theme} sz-${size} ${tscale === 2 ? 'ts-2' : ''}" data-screen="${screen}" data-direction="${direction}" data-theme="${theme}" data-size="${size}" style="${box}">${body}</div>`;
}

window.renderScreen = renderScreen;
window.SCREEN_NAMES = Object.keys(SCREENS);
