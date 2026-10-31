// Screen renderers. Every screen reads the one fixed dataset in data.js and
// returns HTML for a 1366x736 (or requested) desktop frame.
//
// Rules this file follows, mirroring the app: Persian digits only, tabular
// figures on every numeric column, "from/to" and "X of Y" instead of a slash
// between two numbers (a slash is bidi-neutral and flips in an RTL paragraph),
// ThemeMode as the source of the theme control, and a text summary plus a data
// table for every chart.

const { fa, faHM, faLong, faMinutes, faDecimal, faClockHMS, faClockMS, faRatio, faPercent, timeText } = window.MOCK_FMT;
const WEEKDAY_NAMES = window.MOCK_FMT.WEEKDAYS;
const MONTH_NAMES = window.MOCK_FMT.MONTH_NAMES;
const D = window.MOCK_DATA;

const DIRECTION_NAMES = {
  ledger: 'دفتر',
  lab: 'برگهٔ آزمایشگاه',
  midnight: 'شب‌خوان',
};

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

// ThemeMode, not the direction's brightness: a dark-rendered frame is still
// ThemeMode.system in every direction (lib/main.dart:103), and the control must
// say so. The icon follows the mode exactly like home_screen.dart:677.
const THEME_MODES = {
  system: { icon: 'monitor', label: 'سیستم' },
  light: { icon: 'sun', label: 'روشن' },
  dark: { icon: 'moon', label: 'تیره' },
};


function topbar(direction, screen, themeMode) {
  const current = screen === 'session' ? 'review' : screen;
  const mode = THEME_MODES[themeMode] || THEME_MODES.system;
  return `
    <header class="topbar">
      <div class="brand">
        <div class="brand-mark">م</div>
        <div class="brand-name">ردیاب مرور مطالعه</div>
      </div>
      <nav class="nav" aria-label="تب‌های اصلی">
        ${TABS.map(
          (tab) => `<button type="button" class="nav-item" ${current === tab.id ? 'aria-current="page"' : ''}>${icon(tab.icon)}<span>${tab.label}</span></button>`,
        ).join('')}
      </nav>
      <div class="util">
        <button type="button" class="icon-btn" aria-label="تنظیمات و داده‌ها" title="تنظیمات و داده‌ها">${icon('settings')}</button>
        <button type="button" class="icon-btn theme-btn" aria-label="پوسته: ${mode.label}" title="پوسته: ${mode.label} · حالت ${mode.label}">${icon(mode.icon)}</button>
        <button type="button" class="icon-btn" aria-label="راهنمای کلیدهای میان‌بر" title="راهنمای کلیدهای میان‌بر">${icon('info')}</button>
      </div>
    </header>`;
}

function sidebar(direction, activeLesson) {
  return `
    <aside class="sidebar d-${direction}" aria-label="درس‌ها">
      <div class="side-head">
        <div class="side-title">درس‌ها · ${fa(D.LESSONS.length)}</div>
        <button type="button" class="icon-btn" aria-label="افزودن درس" title="افزودن درس">${icon('plus')}</button>
      </div>
      <div class="side-list">
        ${D.LESSONS.map(
          (lesson) => `
          <button type="button" class="lesson-row ${lesson.name === activeLesson ? 'selected' : ''}" ${lesson.name === activeLesson ? 'aria-pressed="true"' : 'aria-pressed="false"'}>
            <div class="lesson-badge">${lesson.name.slice(0, 1)}</div>
            <div class="lesson-text">
              <div class="lesson-name">${lesson.name}</div>
              <div class="lesson-meta num">${faHM(lesson.seconds)} · ${fa(lesson.reviews)} مرور</div>
            </div>
          </button>`,
        ).join('')}
      </div>
      <div class="side-foot">
        <div class="row"><span>جمع مطالعه</span><span class="num">${faLong(D.TOTAL_SECONDS)}</span></div>
        <div class="row"><span>جمع مرور</span><span class="num">${fa(D.TOTAL_REVIEWS)}</span></div>
      </div>
    </aside>`;
}

function frameBody(direction, screen, inner, activeLesson = 'ریاضی', themeMode = 'system') {
  // The main region scrolls at 200% and on short windows, so it takes a tab
  // stop: a scroll container that cannot be reached by keyboard is content a
  // keyboard user cannot read.
  return `<div class="app">${topbar(direction, screen, themeMode)}<div class="body-row">${sidebar(direction, activeLesson)}<main class="main" tabindex="0" aria-label="محتوای اصلی">${inner}</main></div></div>`;
}

/* ---------------- shared bits ---------------- */

function sectionHead(title, trailing = '') {
  return `<div class="section-head"><div class="section-title">${title}</div><div class="sub">${trailing}</div></div>`;
}

function dataTable(headers, rows, caption) {
  return `<details class="data-table"><summary>${caption || 'جدول داده'}</summary><table>
      <thead><tr>${headers.map((header) => `<th class="num">${header}</th>`).join('')}</tr></thead>
      <tbody>${rows.map((row) => `<tr>${row.map((cell) => `<td class="num">${cell}</td>`).join('')}</tr>`).join('')}</tbody>
    </table></details>`;
}

function dateLabel(iso) {
  return iso;
}

function weekLabel(day) {
  return `${fa(day.day)} ${MONTH_NAMES[day.month - 1]}`;
}

/* ---------------- charts ---------------- */

function weeklyBars() {
  const max = Math.max(...D.WEEK.map((day) => day.minutes));
  const busiest = D.WEEK.find((day) => day.minutes === max);
  const avg = D.WEEK_MINUTES / D.WEEK.length;
  const plot = 80;
  const avgBottom = Math.round((avg / max) * plot);
  return `
    <figure class="chart">
      <figcaption class="chart-summary">این هفته ${faMinutes(D.WEEK_MINUTES)} در ${fa(D.WEEK.length)} روز؛ میانگین روز ${faMinutes(D.WEEK_DAY_AVERAGE)}. بیشترین روز ${busiest.day} با ${faMinutes(busiest.minutes)}.</figcaption>
      <div class="bars-wrap" aria-hidden="true">
        <div class="bars" style="height:${plot + 30}px">
          ${D.WEEK.map(
            (day) => `
            <div class="bar-col">
              <div class="bar-val num">${fa(day.minutes)}</div>
              <div class="bar ${day.today ? 'today' : ''}" style="height:${Math.max(2, Math.round((day.minutes / max) * plot))}px"></div>
            </div>`,
          ).join('')}
        </div>
        <div class="avg-line" style="bottom:${avgBottom}px"></div>
      </div>
      <div class="bar-axis" aria-hidden="true">${D.WEEK.map((day) => `<span>${day.day}</span>`).join('')}</div>
      <div class="bar-legend"><i aria-hidden="true"></i><span class="num">خط چین: میانگین روز ${fa(Math.round(avg))} دقیقه</span></div>
      ${dataTable(['روز', 'تاریخ', 'دقیقه'], D.WEEK.map((day) => [day.day, dateLabel(day.iso), fa(day.minutes)]), 'جدول دادهٔ هفته')}
    </figure>`;
}

const HEAT_RAMP = ['var(--heat-0)', 'var(--heat-1)', 'var(--heat-2)', 'var(--heat-3)', 'var(--heat-4)'];

// A calendar: one column per weekday (Saturday rightmost in RTL), one row per
// week, oldest week at the top. The app draws the same grid in
// lib/widgets/activity_heatmap.dart with four rows; twelve rows is the same
// component with weeks: 12.
function heatmap() {
  const max = D.HEAT_STATS.busiestMinutes || 1;
  const head = `${WEEKDAY_NAMES.map((name) => `<th scope="col"><abbr title="${name}">${name.slice(0, 1)}</abbr></th>`).join('')}<th scope="col" class="heat-week-head"><span class="sr-only">هفته</span></th>`;
  const body = D.HEATMAP.map((row) => `
      <tr>
        ${row.map((day) => `
          <td class="heat-cell${day.isToday ? ' is-today' : ''}" data-level="${day.level}"${day.isToday ? ' aria-current="date"' : ''} style="--share:${Math.round((day.minutes / max) * 100)}%;--cell:${HEAT_RAMP[day.level]}">
            <span class="sr-only">${day.weekdayName} ${dateLabel(day.iso)}: ${faMinutes(day.minutes)}</span>
            <span class="heat-bar" aria-hidden="true"></span>
          </td>`).join('')}
        <th scope="row" class="heat-week">${weekLabel(row[0])}</th>
      </tr>`).join('');
  return `
    <figure class="chart heat-chart">
      <figcaption class="chart-summary">${fa(D.HEAT_STATS.totalDays)} روز تقویمی (${fa(12)} هفتهٔ کامل، ${D.HEAT_STATS.start} تا ${D.HEAT_STATS.end}): ${fa(D.HEAT_STATS.activeDays)} روز فعال، مجموع ${faMinutes(D.HEAT_STATS.totalMinutes)}.</figcaption>
      <div class="heat-wrap">
        <table class="heat" aria-describedby="heat-scale">
          <caption class="sr-only">فعالیت روزانه: ردیف‌ها هفته‌ها (قدیم به جدید) و ستون‌ها شنبه تا جمعه</caption>
          <thead><tr>${head}</tr></thead>
          <tbody>${body}</tbody>
        </table>
        <div class="heat-side">
          <div class="heat-legend">
            <span>کمتر</span>${HEAT_RAMP.map((color) => `<i style="background:${color}" aria-hidden="true"></i>`).join('')}<span>بیشتر</span>
          </div>
          <p class="heat-note" id="heat-scale">رنگ = سهم روز از پرکارترین روز همین ۸۴ روز (آستانه‌ها ۱۰٪، ۳۰٪، ۵۸٪)؛ نوار پایین هر خانه همان سهم را بدون رنگ نشان می‌دهد.</p>
          <dl class="kv heat-kv">
            <div class="row"><dt>روزهای فعال</dt><dd class="num">${faRatio(D.HEAT_STATS.activeDays, D.HEAT_STATS.totalDays)}</dd></div>
            <div class="row"><dt>پرکارترین روز</dt><dd class="num">${D.HEAT_STATS.busiestDate} · ${faMinutes(D.HEAT_STATS.busiestMinutes)}</dd></div>
            <div class="row"><dt>میانگین روز فعال</dt><dd class="num">${faMinutes(D.HEAT_STATS.averageActiveMinutes)}</dd></div>
            <div class="row"><dt>میانگین هفته</dt><dd class="num">${faMinutes(D.HEAT_STATS.averageWeekMinutes)}</dd></div>
          </dl>
        </div>
      </div>
      ${dataTable(
        ['تاریخ', 'روز', 'دقیقه', 'مرور'],
        D.HEATMAP.flat().map((day) => [dateLabel(day.iso), day.weekdayName, fa(day.minutes), fa(day.parts.length)]),
        'جدول دادهٔ ۸۴ روز',
      )}
    </figure>`;
}

function lessonBars() {
  const max = Math.max(...D.LESSONS.map((lesson) => lesson.seconds));
  const busiest = D.LESSONS.reduce((a, b) => (a.seconds >= b.seconds ? a : b));
  const quietest = D.LESSONS.reduce((a, b) => (a.seconds <= b.seconds ? a : b));
  return `
    <figure class="chart">
      <figcaption class="chart-summary">بیشترین زمان برای ${busiest.name} (${faHM(busiest.seconds)}) و کمترین برای ${quietest.name} (${faHM(quietest.seconds)})؛ مجموع ${faLong(D.TOTAL_SECONDS)} در ${fa(D.LESSONS.length)} درس.</figcaption>
      <div class="hbars" aria-hidden="true">${D.LESSONS.map(
        (lesson) => `
        <div class="hbar-row">
          <div class="body">${lesson.name}</div>
          <div class="hbar-track"><div class="hbar-fill" style="width:${Math.max(3, Math.round((lesson.seconds / max) * 100))}%"></div></div>
          <div class="v num">${faHM(lesson.seconds)}</div>
        </div>`,
      ).join('')}</div>
      ${dataTable(['درس', 'زمان', 'مرور'], D.LESSONS.map((lesson) => [lesson.name, faHM(lesson.seconds), fa(lesson.reviews)]), 'جدول دادهٔ درس‌ها')}
    </figure>`;
}

// Radar over four dimensions, one polygon per lesson. Every axis is normalised
// against the max of that same axis across the four lessons. It exists in the
// specimen only, as the comparison that was rejected for the interface.
const RADAR_AXES = [
  { key: 'hours', label: 'ساعات' },
  { key: 'reviews', label: 'مرور' },
  { key: 'regularity', label: 'نظم' },
  { key: 'quality', label: 'کیفیت' },
];
const REGULARITY = { ریاضی: 61, زیست: 72, شیمی: 68, فیزیک: 44 };
const QUALITY = { ریاضی: 3.1, زیست: 3.6, شیمی: 3.4, فیزیک: 2.7 };

// Drawn in its own 132-unit box so the 12px axis labels stay 12px: a 200-unit
// viewBox scaled into 132px would shrink them to ~8px and break the type floor.
function radar(size = 132) {
  const centre = size / 2;
  const maxRadius = size / 2 - 32;
  const labelRadius = maxRadius + 13;
  const maxH = Math.max(...D.LESSONS.map((lesson) => lesson.seconds));
  const maxR = Math.max(...D.LESSONS.map((lesson) => lesson.reviews));
  const pointAt = (index, radius) => {
    const angle = (Math.PI * 2 * index) / RADAR_AXES.length - Math.PI / 2;
    return [centre + Math.cos(angle) * radius, centre + Math.sin(angle) * radius];
  };
  const pts = (lesson) => {
    const values = [
      lesson.seconds / maxH,
      lesson.reviews / maxR,
      REGULARITY[lesson.name] / 84,
      QUALITY[lesson.name] / 4,
    ];
    return values.map((value, index) => pointAt(index, maxRadius * value));
  };
  return `
    <svg viewBox="0 0 ${size} ${size}" width="${size}" height="${size}" role="img" aria-label="رادار چهار شاخص برای چهار درس؛ خلاصه و جدول داده در ادامهٔ همین بخش">
      ${[0.35, 0.68, 1]
        .map((step) => `<circle cx="${centre}" cy="${centre}" r="${(maxRadius * step).toFixed(1)}" fill="none" stroke="var(--rule)" stroke-width="0.8" vector-effect="non-scaling-stroke"/>`)
        .join('')}
      ${RADAR_AXES.map((_, index) => {
        const [x, y] = pointAt(index, maxRadius);
        return `<line x1="${centre}" y1="${centre}" x2="${x.toFixed(1)}" y2="${y.toFixed(1)}" stroke="var(--rule)" stroke-width="0.8" vector-effect="non-scaling-stroke"/>`;
      }).join('')}
      ${D.LESSONS.map(
        (lesson) => `<polygon points="${pts(lesson)
          .map((point) => point.map((value) => value.toFixed(1)).join(','))
          .join(' ')}" fill="none" stroke="var(--l${lesson.id + 1})" stroke-width="1.6" vector-effect="non-scaling-stroke"/>`,
      ).join('')}
      ${RADAR_AXES.map((axis, index) => {
        const [x, y] = pointAt(index, labelRadius);
        return `<text x="${x.toFixed(1)}" y="${(y + 4).toFixed(1)}" font-size="12" fill="var(--ink-3)" text-anchor="middle">${axis.label}</text>`;
      }).join('')}
    </svg>
    <div class="radar-legend">${D.LESSONS.map((lesson) => `<span><i style="background:var(--l${lesson.id + 1})"></i>${lesson.name}</span>`).join('')}</div>`;
}

/* ---------------- screens ---------------- */

function queueBadge(row) {
  if (row.active) return '<span class="badge accent">در حال مرور</span>';
  if (row.overdueDays > 0) return '<span class="badge warn">عقب‌افتاده</span>';
  return '<span class="badge">امروز</span>';
}

function queueRows() {
  return D.DUE_QUEUE.map(
    (row) => `
      <div class="queue-row">
        <div class="lesson-badge" aria-hidden="true">${row.lesson.slice(0, 1)}</div>
        <div>
          <div class="name">${row.lesson}</div>
          <div class="meta num">سررسید ${row.due} · ${row.overdueDays > 0 ? `${fa(row.overdueDays)} روز عقب‌افتاده` : 'همین امروز'} · مرحلهٔ ${fa(row.round)}</div>
        </div>
        ${queueBadge(row)}
        <button type="button" class="btn ghost">${icon('play')}<span>شروع</span></button>
      </div>`,
  ).join('');
}

function reviewScreen(direction) {
  const lesson = D.LESSONS.find((item) => item.name === 'ریاضی');
  const due = D.DUE_QUEUE.find((row) => row.lesson === 'ریاضی');
  const hero = `
    <div class="hero">
      <div class="label">درس انتخاب‌شده</div>
      <div class="hero-line">
        <div class="hero-name num">${lesson.name}</div>
        <div class="sub num">${faHM(lesson.seconds)} · ${fa(lesson.reviews)} مرور</div>
      </div>
      <div class="sub num">آخرین مرور ${due.last} · سررسید ${due.due} · ${fa(due.overdueDays)} روز عقب‌افتاده</div>
    </div>`;
  const cta = `
    <div class="cta-row">
      <button type="button" class="btn primary tall">${icon('play')}<span>شروع مرور</span></button>
      <button type="button" class="btn tall">${icon('plus')}<span>ثبت دستی</span></button>
    </div>`;

  const report = `
    <div class="report-bar">
      <div class="report-title">${icon('chevron', 'ico sm')}<span>گزارش هفته</span></div>
      <div class="sub">${fa(D.WEEKLY_REPORT.length)} نکته · باز کردن</div>
    </div>
    <ul class="report-lines">${D.WEEKLY_REPORT.map((line) => `<li>${line}</li>`).join('')}</ul>`;

  const intervals = `
    <div class="intervals-row">
      <div class="label">بازه‌های مرور (روز)</div>
      ${[3, 7, 14, 45].map((days) => `<div class="chip num" aria-hidden="true">${fa(days)}</div>`).join('')}
      <div class="sub">ترتیب پله‌های زنجیره؛ با کیفیت پایین‌تر، فاصله کوتاه‌تر می‌شود.</div>
    </div>`;

  const queueHint = `
    <div class="hint queue-hint">
      <span>ترتیب صف: عقب‌افتاده‌ها اول، سپس نزدیک‌ترین سررسید؛ ریسک فراموشی فقط داخل هر کلاس و از ${fa(5)} مورد به بالا.</span>
      <span class="num">آخرین جلسه: امروز ۱۰:۳۳ — فیزیک، ۲۳ دقیقه، مطالعه.</span>
    </div>`;

  const railLast = `<div><div class="label">آخرین جلسه</div><div class="body num">امروز ۱۰:۳۳</div><div class="sub num">فیزیک · ۲۳ دقیقه</div></div>`;

  const todayLine = `
    <div class="kv goal-block">
      <div class="row"><dt>امروز</dt><dd class="num">${fa(D.TODAY_MINUTES)} از ${fa(D.GOAL_MINUTES)} دقیقه</dd></div>
      <div class="meter" role="img" aria-label="پیشرفت هدف امروز ${fa(D.TODAY_GOAL_PERCENT)} درصد"><div style="width:${D.TODAY_GOAL_PERCENT}%"></div></div>
      <div class="sub num">${fa(D.TODAY_GOAL_PERCENT)}٪ از هدف روزانه</div>
    </div>`;

  if (direction === 'ledger') {
    return `
      <div class="ledger-grid">
        <div class="ledger-main">
          <div class="hero-row">${hero}${cta}</div>
          <hr class="rule section-gap">
          ${sectionHead('در نوبت مرور', `${fa(D.DUE_QUEUE.length)} مورد`)}
          ${queueRows()}
          <div class="section">${report}</div>
          <div class="section">${intervals}</div>
          <div class="push-bottom">${queueHint}</div>
        </div>
        <div class="rail">
          <div><div class="label">امروز</div><div class="body num">جمعه ${D.WEEK[D.WEEK.length - 1].iso}</div></div>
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
      <div class="lab-bar"><div class="kicker">صف مرور</div><div class="sub num">جمعه ${D.WEEK[D.WEEK.length - 1].iso} · ۱۴:۰۵</div></div>
      <div class="metric-grid">
        <div class="metric"><div class="v num">${fa(D.TODAY_MINUTES)}</div><div class="k">دقیقه امروز</div></div>
        <div class="metric"><div class="v num">${fa(D.DUE_QUEUE.length)}</div><div class="k">در نوبت</div></div>
        <div class="metric"><div class="v num">${fa(D.WEEK_MINUTES)}</div><div class="k">دقیقه این هفته</div></div>
        <div class="metric"><div class="v num">${fa(D.TODAY_GOAL_PERCENT)}٪</div><div class="k">از هدف امروز</div></div>
      </div>
      <div class="section row-between">
        <div class="stack-8">
          <div class="kicker">درس فعال</div>
          <div class="hero-name">${lesson.name}</div>
          <div class="sub num">${faHM(lesson.seconds)} · ${fa(lesson.reviews)} مرور · سررسید ${due.due}</div>
        </div>
        ${cta}
      </div>
      <div class="section">${sectionHead('صف مرور', 'به ترتیب سررسید')}${queueRows()}</div>
      <div class="section">${report}</div>
      <div class="section">${intervals}</div>
      ${queueHint}`;
  }

  return `
    <div class="hero-row">${hero}${cta}</div>
    <div class="section">${todayLine}</div>
    <div class="section">${sectionHead('در نوبت مرور', `${fa(D.DUE_QUEUE.length)} مورد`)}${queueRows()}</div>
    <div class="section">${report}</div>
    <div class="section">${intervals}</div>
    ${queueHint}`;
}

function sessionScreen(direction) {
  const active = D.ACTIVE_SESSION;
  const running = `
    <div class="label running-label"><span class="dot" aria-hidden="true"></span> در حال مرور · ${active.lesson}</div>
    <div class="timer-num num">${faClockHMS(active.elapsedSeconds)}</div>
    <div class="timer-cap num">شروع ${active.startText} · هدف این جلسه ${faMinutes(active.goalMinutes)}</div>`;
  const controls = `
    <div class="cta-row">
      <button type="button" class="btn tall">${icon('pause')}<span>توقف</span></button>
      <button type="button" class="btn primary tall">${icon('save')}<span>پایان و ثبت</span></button>
      <button type="button" class="btn tall danger">${icon('trash')}<span>حذف</span></button>
    </div>`;
  // The dialog in quality_rating_dialog.dart offers exactly these four options;
  // quality is nullable and "بدون بازخورد" is a valid answer.
  const qualityOptions = [
    { value: 0, label: 'فراموش کردم', icon: 'close' },
    { value: 3, label: 'سخت بود', icon: 'arrowDown' },
    { value: 1, label: 'معمولی', icon: 'pause' },
    { value: 2, label: 'راحت بودم', icon: 'check' },
  ];
  const quality = `
    <div>
      <div class="label block-label">کیفیت این مرور</div>
      <div class="quality">
        ${qualityOptions.map((option) => `<button type="button" class="quality-option" aria-pressed="false">${icon(option.icon, 'ico sm')}<span>${option.label}</span><span class="quality-id num">${fa(option.value)}</span></button>`).join('')}
      </div>
      <div class="sub">اختیاری؛ بدون پاسخ هم ثبت می‌شود و فاصلهٔ بعدی از برنامهٔ پایه می‌آید.</div>
    </div>`;
  const notes = `
    <div>
      <div class="label block-label">یادداشت جلسه</div>
      <div class="field note-field">مشتق‌های جزئی، تمرین ۷ تا ۹ حل شد…</div>
    </div>`;
  const hudStrip = `
    <div class="hud-strip">
      <div class="kv">
        <div class="row"><dt>پیشرفت امروز</dt><dd class="num">${faRatio(D.TODAY_MINUTES, D.GOAL_MINUTES)} دقیقه</dd></div>
        <div class="meter" role="img" aria-label="پیشرفت هدف امروز ${fa(D.TODAY_GOAL_PERCENT)} درصد"><div style="width:${D.TODAY_GOAL_PERCENT}%"></div></div>
      </div>
      <div class="kv"><div class="row"><dt>در نوبت مرور</dt><dd class="num">${fa(D.DUE_QUEUE.length)} مورد</dd></div></div>
      <div class="kv"><div class="row"><dt>حالت جلسه</dt><dd>فعال · پنجرهٔ شناور</dd></div></div>
    </div>`;

  const sessionHint = `
    <div class="hint session-hint">بستن پنجرهٔ شناور جلسه را ذخیره نمی‌کند؛ ثبت فقط با «پایان و ثبت» انجام می‌شود.</div>
    <div class="shortcut-row">
      <span class="sub"><span class="kbd">Space</span> توقف / ادامه</span>
      <span class="sub"><span class="ltr"><span class="kbd">Ctrl</span> + <span class="kbd">Enter</span></span> پایان و ثبت</span>
      <span class="sub"><span class="kbd">Esc</span> بستن پنجرهٔ شناور</span>
    </div>`;

  // The floating review window really is 380x100 (review_overlay.dart), so it is
  // drawn at that size instead of as a scaled-up card.
  const overlayProgress = Math.round((active.elapsedSeconds / (active.goalMinutes * 60)) * 100);
  const overlay = `
    <div class="overlay-sample">
      <div class="overlay-box">
        <div class="overlay-head">
          <div class="overlay-title"><span class="dot" aria-hidden="true"></span><span>${active.lesson}</span></div>
          <div class="overlay-right">
            <div class="overlay-time num">${faClockMS(active.elapsedSeconds)}</div>
            <span class="overlay-close" aria-hidden="true">${icon('close', 'ico sm')}</span>
          </div>
        </div>
        <div class="meter small" role="img" aria-label="پیشرفت این جلسه ${fa(overlayProgress)} درصد"><div style="width:${overlayProgress}%"></div></div>
      </div>
      <div class="hint">پنجرهٔ شناور مرور · ۳۸۰×۱۰۰ · بدون قاب، همیشه رو، جابه‌جایی با نوار عنوان</div>
    </div>`;

  if (direction === 'lab') {
    return `
      <div class="lab-bar"><div class="kicker">جلسهٔ فعال</div><div class="sub num">شروع ${active.startText} · ${faClockHMS(active.elapsedSeconds)} گذشته</div></div>
      <div class="section session-top">
        <div>${running}${controls}</div>
        ${overlay}
      </div>
      <div class="section">${hudStrip}</div>
      <div class="section two-col">${quality}${notes}</div>
      ${sessionHint}`;
  }
  if (direction === 'midnight') {
    return `
      <div class="session-top"><div>${running}${controls}</div>${overlay}</div>
      <div class="section">${hudStrip}</div>
      <div class="section two-col wide-left">${quality}${notes}</div>
      ${sessionHint}`;
  }
  return `
    <div class="session-top"><div>${running}${controls}</div>${overlay}</div>
    <div class="section">${hudStrip}</div>
    <div class="section two-col">${quality}${notes}</div>
    ${sessionHint}`;
}

function historyScreen(direction) {
  const filters = `
    <div class="filter-row">
      <div class="field search-field">${icon('search', 'ico sm')}<span>جست‌وجوی درس یا یادداشت</span></div>
      <div class="chip-group" role="group" aria-label="بازهٔ تاریخچه">
        <button type="button" class="chip" aria-pressed="true">۷ روز</button>
        <button type="button" class="chip" aria-pressed="false">۲۸ روز</button>
        <button type="button" class="chip" aria-pressed="false">۹۰ روز</button>
        <button type="button" class="chip" aria-pressed="false">کل</button>
      </div>
      <div class="filter-actions">
        <button type="button" class="btn">${icon('filter')}<span>فیلترها</span></button>
        <button type="button" class="btn">${icon('download')}<span>خروجی</span></button>
      </div>
    </div>`;

  const rows = D.HISTORY.map(
    (row) => `
      <tr>
        <td class="num">${row.iso}</td>
        <td class="num">${row.from} تا ${row.to}</td>
        <td>${row.lesson}</td>
        <td class="num">${faMinutes(row.minutes)}</td>
        <td>${row.kind === 'review' ? `<span class="badge">مرور ${fa(row.round)}</span>` : '<span class="badge">مطالعه</span>'}</td>
        <td class="num quality-cell">${row.qualityLabel || '—'}</td>
      </tr>`,
  ).join('');

  const table = `
    <table class="grid history-table">
      <caption class="sr-only">جلسه‌های هفت روز اخیر</caption>
      <thead><tr><th class="num">تاریخ</th><th class="num">بازه</th><th>درس</th><th class="num">مدت</th><th>مرحله</th><th class="num">کیفیت</th></tr></thead>
      <tbody>${rows}</tbody>
    </table>
    <div class="table-foot sub">
      <span class="num">${fa(D.HISTORY.length)} جلسه · جمع ${faHM(D.HISTORY_MINUTES * 60)}</span>
      <span>تاریخ‌ها جلالی و دقیق‌اند؛ هیچ تاریخ نسبی نمایش داده نمی‌شود.</span>
    </div>`;

  if (direction === 'lab') {
    return `<div class="lab-bar"><div class="kicker">تاریخچهٔ جلسه‌ها</div><div class="sub num">${fa(D.TOTAL_REVIEWS)} مرور ثبت‌شده</div></div>
      <div class="section">${filters}</div>
      <div class="section">${table}</div>`;
  }
  if (direction === 'ledger') {
    return `<div class="ledger-grid"><div class="ledger-main">
      <div class="row-between baseline">
        <div class="section-title">تاریخچهٔ جلسه‌ها</div><div class="sub num">${fa(D.HISTORY.length)} جلسه</div>
      </div>
      <hr class="rule">
      ${filters}
      <div class="section">${table}</div>
    </div>
    <div class="rail">
      <div><div class="label">بازهٔ نمایش</div><div class="body">۷ روز گذشته</div></div>
      <hr class="rule">
      <div><div class="label">جمع بازه</div><div class="body num">${faHM(D.WEEK_MINUTES * 60)}</div></div>
      <div><div class="label">میانگین روز</div><div class="body num">${faMinutes(D.WEEK_DAY_AVERAGE)}</div></div>
      <hr class="rule">
      <div class="hint">همهٔ جلسه‌ها شمارش می‌شوند، حتی اگر در صف مرور نباشند.</div>
    </div></div>`;
  }
  return `<div class="row-between baseline">
      <div class="section-title">تاریخچهٔ جلسه‌ها</div><div class="sub num">${fa(D.HISTORY.length)} جلسه · جمع ${faHM(D.HISTORY_MINUTES * 60)}</div>
    </div>
    <div class="section">${filters}</div>
    <div class="section">${table}</div>`;
}

function rangeChips() {
  return `<div class="chip-group" role="group" aria-label="بازهٔ آمار">
      <button type="button" class="chip" aria-pressed="false">۷ روز</button>
      <button type="button" class="chip" aria-pressed="false">۲۸ روز</button>
      <button type="button" class="chip" aria-pressed="true">۹۰ روز</button>
      <button type="button" class="chip" aria-pressed="false">کل</button>
    </div>`;
}

function statsScreen(direction) {
  const anchor = (variant) => {
    if (variant === 'ledger') {
      return `<div class="hero">
        <div class="label">مجموع زمان مطالعه · ${fa(D.RANGE.days)} روز اخیر</div>
        <div class="hero-num num">${faLong(D.RANGE.seconds)}</div>
        <div class="anchor-meta num">
          <span class="sub">${fa(D.RANGE.reviews)} مرور · ${fa(D.LESSONS.length)} درس · ${fa(D.RANGE.activeDays)} روز فعال</span>
        </div>
      </div>`;
    }
    if (variant === 'lab') {
      return `<div class="hero">
        <div class="kicker">مجموع زمان مطالعه</div>
        <div class="hero-num num">${faLong(D.RANGE.seconds)}</div>
        <div class="sub num">${fa(D.RANGE.reviews)} مرور · ${fa(D.LESSONS.length)} درس · ${fa(D.RANGE.activeDays)} روز فعال، در ${fa(D.RANGE.days)} روز اخیر</div>
      </div>`;
    }
    return `<div class="hero">
      <div class="label">مجموع مطالعه · ${fa(D.RANGE.days)} روز</div>
      <div class="hero-num num">${faLong(D.RANGE.seconds)}</div>
      <div class="sub num">${fa(D.RANGE.reviews)} مرور در ${fa(D.LESSONS.length)} درس</div>
    </div>`;
  };

  const shareBlock = lessonBars();

  if (direction === 'ledger') {
    return `<div class="ledger-grid"><div class="ledger-main">
      ${anchor('ledger')}
      <div class="range-bar">
        <div class="label">بازه</div>${rangeChips()}
      </div>
      <div class="section">${sectionHead('ساعات مطالعه', `این هفته · ${faMinutes(D.WEEK_MINUTES)}`)}${weeklyBars()}</div>
      <div class="section">${sectionHead('فعالیت روزانه', `${fa(12)} هفته · ${fa(84)} روز`)}${heatmap()}</div>
      <div class="section">${sectionHead('سهم درس‌ها', `کل ${faLong(D.TOTAL_SECONDS)}`)}${shareBlock}</div>
    </div>
    <div class="rail">
      <div><div class="label">بازهٔ آمار</div><div class="body num">${fa(D.RANGE.days)} روز اخیر</div></div>
      <div><div class="label">زمان بازه</div><div class="body num">${faLong(D.RANGE.seconds)}</div></div>
      <div><div class="label">میانگین روز فعال</div><div class="body num">${faMinutes(Math.round(D.RANGE.seconds / 60 / D.RANGE.activeDays))}</div></div>
      <hr class="rule">
      <div><div class="label">ساعت اوج</div><div class="body num">${timeText(D.RANGE.peakHour, 0)}</div></div>
      <div><div class="label">روزهای فعال</div><div class="body num">${faRatio(D.RANGE.activeDays, D.RANGE.days)}</div></div>
      <div class="hint">ساعت اوج = ساعتی که بیشترین جلسه در آن شروع شده، نه بیشترین دقیقه.</div>
    </div></div>`;
  }

  if (direction === 'lab') {
    return `
      <div class="lab-bar"><div class="kicker">آمار</div>${rangeChips()}</div>
      <div class="section lab-split">
        <div>${anchor('lab')}</div>
        <div class="stack-8">
          <div class="kicker">دقیقهٔ هفته</div>
          ${weeklyBars()}
        </div>
      </div>
      <div class="section lab-split heat-split">
        <div>
          <div class="kicker">فعالیت · ۱۲ هفته</div>
          ${heatmap()}
        </div>
        <div>
          <div class="kicker">سهم زمان · بر پایهٔ ثانیه‌های ثبت‌شده</div>
          ${shareBlock}
        </div>
      </div>
      <div class="section">
        <table class="grid lesson-table">
          <caption class="sr-only">آمار هر درس در ۹۰ روز اخیر</caption>
          <thead><tr><th>درس</th><th class="num">زمان</th><th class="num">مرور</th><th class="num">آخرین مرور</th></tr></thead>
          <tbody>${D.RANGE.perLesson.map(
            (lesson) => `<tr><td>${lesson.name}</td><td class="num">${faHM(lesson.seconds)}</td><td class="num">${fa(lesson.reviews)}</td><td class="num">${lesson.last}</td></tr>`,
          ).join('')}</tbody>
        </table>
      </div>`;
  }

  return `
    <div class="row-between end">${anchor('midnight')}${rangeChips()}</div>
    <div class="section">${sectionHead('ساعات مطالعه', `این هفته · ${faMinutes(D.WEEK_MINUTES)}`)}${weeklyBars()}</div>
    <div class="section">${sectionHead('سهم درس‌ها', `${faLong(D.TOTAL_SECONDS)} · همهٔ درس‌ها`)}${shareBlock}</div>
    <div class="section">${sectionHead('فعالیت روزانه', `${fa(12)} هفته · ${fa(D.HEAT_STATS.totalDays)} روز`)}${heatmap()}</div>`;
}

function settingsScreen(direction, themeMode = 'system') {
  const themeRow = `
    <div class="chip-group" role="group" aria-label="پوسته">
      ${Object.entries(THEME_MODES)
        .map(
          ([mode, meta]) =>
            `<button type="button" class="chip" aria-pressed="${mode === themeMode ? 'true' : 'false'}">${icon(meta.icon, 'ico sm')} ${meta.label}</button>`,
        )
        .join('')}
    </div>`;
  const goalRow = `
    <div class="goal-row">
      <div class="chip num" aria-hidden="true">${fa(D.GOAL_MINUTES)} دقیقه</div>
      <div class="goal-slider" aria-hidden="true"><span style="width:${Math.round((D.GOAL_MINUTES / 480) * 100)}%"></span></div>
      <div class="sub num">۱۵ تا ۴۸۰</div>
    </div>`;
  const intervalRow = `
    <div class="interval-row">${[3, 7, 14, 45].map((days) => `<div class="field num" aria-hidden="true">${fa(days)}</div>`).join('')}</div>
    <div class="sub">۱ تا ۳۶۵۰ روز؛ ترتیب پله‌های زنجیرهٔ مرور.</div>`;
  // Backup, restore and Firebase sync exist (backup_service.dart,
  // import_service.dart, firestore_sync_service.dart). "Delete all data" does
  // not exist in HEAD, so it is not drawn here.
  const dataRows = [
    { icon: 'download', title: 'پشتیبان‌گیری', sub: `آخرین نسخه ${D.LAST_BACKUP.date} · ${D.LAST_BACKUP.time} · ${fa(D.LAST_BACKUP.lessons)} درس · ${fa(D.LAST_BACKUP.reviews)} جلسه`, action: 'گرفتن نسخه' },
    { icon: 'upload', title: 'بازیابی از فایل', sub: 'فایل پشتیبان JSON با پیش‌نمایش پیش از اعمال', action: 'انتخاب فایل' },
    { icon: 'sync', title: 'همگام‌سازی ابری', sub: 'خاموش · Firebase اختیاری است', action: 'تنظیم' },
  ];
  const dataList = dataRows
    .map(
      (row) => `
      <div class="data-row">
        <div class="data-main">${icon(row.icon, 'ico sm')}
          <div><div class="body strong">${row.title}</div><div class="sub">${row.sub}</div></div>
        </div>
        <button type="button" class="btn ghost">${row.action}</button>
      </div>`,
    )
    .join('');

  const block = (title, body, note) => `
    <div class="settings-block">
      <div><div class="body strong">${title}</div>${note ? `<div class="sub">${note}</div>` : ''}</div>
      <div>${body}</div>
    </div>`;

  return `
    <div class="row-between baseline">
      <div class="section-title">تنظیمات و داده‌ها</div>
      <div class="sub num">نسخهٔ ۱٫۵٫۳۱</div>
    </div>
    <div class="scroll settings-scroll">
      ${block('پوسته', themeRow, 'حالت سیستم پیش‌فرض است و با تنظیمات ویندوز هماهنگ می‌شود')}
      ${block('هدف روزانه', goalRow, 'مبنای نوار پیشرفت و گزارش هفته')}
      ${block('بازه‌های مرور', intervalRow, 'ترتیب مراحل تکرار فاصله‌دار')}
      ${block('داده‌ها', dataList, 'همه‌چیز محلی است مگر همگام‌سازی را روشن کنید')}
      ${block('درباره', '<div class="body">ردیاب مرور مطالعه · ساخته‌شده برای دسکتاپ ویندوز · بدون تبلیغ و بدون حساب اجباری</div>')}
    </div>`;
}

function specimenScreen(direction) {
  const typeScale = [
    { tag: 'لنگر', size: 48, text: '۱۴۱ ساعت' },
    { tag: 'بخش', size: 20, text: 'ساعات مطالعه' },
    { tag: 'زیرعنوان', size: 16, text: 'سهم درس‌ها' },
    { tag: 'بدنه', size: 14, text: 'مشتق‌های جزئی، تمرین ۷ تا ۹ حل شد.' },
    { tag: 'برچسب', size: 12, text: 'سررسید ۱۴۰۵/۰۸/۰۸' },
  ]
    .map(
      (item) => `<div class="typo-row"><div class="tag">${item.tag} · ${fa(item.size)} پیکسل</div>
        <div class="${item.size === 48 ? 'num' : ''}" style="font-size:calc(${item.size}px * var(--tscale));font-weight:${item.size === 12 ? 400 : 700}">${item.text}</div></div>`,
    )
    .join('');

  const swatchNames = [
    ['ink', 'متن'],
    ['ink-2', 'متن ثانویه'],
    ['ink-3', 'متن کم‌رنگ'],
    ['accent', 'تأکید'],
    ['data', 'داده'],
    ['today', 'امروز'],
    ['pos', 'موفق'],
    ['neg', 'منفی'],
    ['month', 'ماه'],
  ];
  const swatches = swatchNames
    .map(
      ([name, label]) => `<div class="swatch" data-swatch="${name}"><div class="chip-color" data-fill="${name}"></div><div class="meta"><b>${label}</b><span data-ratio></span><code class="token" dir="ltr">--${name}</code></div></div>`,
    )
    .join('');
  const contrastPairs = [
    ['متن اصلی', 'ink', 'bg'],
    ['متن ثانویه', 'ink-2', 'bg'],
    ['متن کم‌رنگ', 'ink-3', 'bg'],
    ['تأکید روی زمینه', 'accent', 'accent-soft'],
    ['متن دکمه', 'accent-ink', 'accent'],
    ['داده', 'data', 'bg'],
    ['امروز', 'today', 'bg'],
    ['موفق', 'pos', 'bg'],
    ['هشدار', 'warn', 'bg'],
    ['ماه', 'month', 'bg'],
    ['منفی', 'neg', 'bg'],
  ];
  const contrastTable = `
    <table class="contrast-table">
      <caption class="sr-only">نسبت کنتراست نقش‌های رنگ در همین پوسته</caption>
      <thead><tr><th>نقش</th><th>نمونه</th><th>نسبت</th><th>AA</th></tr></thead>
      <tbody>${contrastPairs.map(
        ([label, foreground, background]) => `
        <tr data-contrast-row data-fg="${foreground}" data-bg="${background}">
          <td>${label}</td>
          <td><i class="contrast-swatch" style="color:var(--${foreground});background:var(--${background})">Aa</i></td>
          <td class="num" data-contrast-value>در انتظار سنجش</td>
          <td data-contrast-aa>—</td>
        </tr>`,
      ).join('')}</tbody>
    </table>
    <div class="sub contrast-note">آستانهٔ متن عادی: ۴٫۵:۱ · اندازه‌گیری از رنگ‌های محاسبه‌شدهٔ همین پوسته</div>`;

  const spacing = [4, 8, 12, 16, 24, 32]
    .map((value) => `<div class="spacing-item"><div style="width:${value}px;height:10px;background:var(--accent)"></div><div class="sub num">${fa(value)}</div></div>`)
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
    <div class="keyboard-list">
      <div class="sub"><span class="kbd">Tab</span> جابه‌جایی بین کنترل‌ها</div>
      <div class="sub"><span class="kbd">Enter</span> یا <span class="kbd">Space</span> فعال‌سازی</div>
      <div class="sub"><span class="kbd">Esc</span> بستن دیالوگ و پنجرهٔ شناور</div>
      <div class="sub"><span class="ltr"><span class="kbd">Ctrl</span> + <span class="kbd">Enter</span></span> تأیید فرم</div>
      <div class="sub"><span class="kbd">↑</span><span class="kbd">↓</span> حرکت در صف مرور</div>
    </div>`;

  const qualityBlock = `
    <div class="quality-id-list">
      ${[
        [0, 'فراموش کردم'],
        [3, 'سخت بود'],
        [1, 'معمولی'],
        [2, 'راحت بودم'],
      ]
        .map(([value, label]) => `<div class="row"><span>${label}</span><code class="token num" dir="ltr">${fa(value)}</code></div>`)
        .join('')}
      <div class="sub">شناسه‌های ذخیره‌شده (۰، ۳، ۱، ۲) و پاسخ خالی مجاز است.</div>
    </div>`;

  const maxHours = faHM(Math.max(...D.LESSONS.map((lesson) => lesson.seconds)));
  const maxReviews = fa(Math.max(...D.LESSONS.map((lesson) => lesson.reviews)));
  const radarCompare = `
    <div class="radar-samples">
      <div class="radar-sample"><div class="sub">رادار · ۴ محور نرمال‌شده نسبت به بیشینهٔ همان محور</div>${radar()}</div>
      <div class="radar-sample"><div class="sub">میلهٔ افقی · ساعات مطالعه هر درس</div>${lessonBars()}</div>
    </div>
    <div class="sub radar-scale">بیشینهٔ محورها: زمان مطالعه ${maxHours} · مرور ${maxReviews} · نظم ۸۴ روز · کیفیت ۴</div>
    <div class="hint radar-decision">ردشده برای رابط نهایی: رادار چهار درس را هم‌زمان روی چهار محور مقایسه می‌کند ولی خواندن «چه کسی وقت بیشتری گرفته» از آن سخت است و محورهای نظم/کیفیت در کد امروز ساخته نمی‌شوند. میلهٔ افقی همان پاسخ را در یک نگاه می‌دهد. رادار فقط همین‌جا، برای مقایسه، می‌ماند.</div>`;

  const block = ([title, body]) => `<div class="spec-block"><h4>${title}</h4>${body}</div>`;
  const columns = [
    [
      ['مقیاس تایپ', typeScale],
      ['فاصله‌گذاری', `<div class="spacing-samples">${spacing}</div>`],
      ['نوار پیشرفت', `<div class="kv goal-block"><div class="row"><dt>امروز</dt><dd class="num">${fa(D.TODAY_MINUTES)} از ${fa(D.GOAL_MINUTES)}</dd></div><div class="meter" role="img" aria-label="پیشرفت هدف امروز ${fa(D.TODAY_GOAL_PERCENT)} درصد"><div style="width:${D.TODAY_GOAL_PERCENT}%"></div></div></div>`],
      ['کیبورد', keyboard],
      ['منوی سه‌نقطه', `<div class="menu"><div class="menu-item">${icon('edit', 'ico sm')} ویرایش درس</div><div class="menu-item">${icon('clock', 'ico sm')} ثبت دستی مرور</div><div class="menu-item">${icon('download', 'ico sm')} خروجی این درس</div><div class="menu-sep"></div><div class="menu-item">${icon('trash', 'ico sm')} حذف درس</div></div>`],
    ],
    [
      ['رنگ‌ها و کنتراست', `<div class="swatch-grid">${swatches}</div>${contrastTable}`],
      ['دکمه‌ها', `<div class="state-row"><button type="button" class="btn primary">${icon('play')}<span>شروع مرور</span></button><button type="button" class="btn">${icon('plus')}<span>ثبت دستی</span></button><button type="button" class="btn icon-only" aria-label="گزینه‌های بیشتر">${icon('more')}</button><button type="button" class="btn ghost">انصراف</button></div>`],
      ['بج‌ها', `<div class="state-row"><span class="badge">مرور ۲</span><span class="badge accent">امروز</span><span class="badge warn">عقب‌افتاده</span><span class="badge neg">فراموش کردم</span></div>`],
      ['کیفیت مرور', qualityBlock],
      ['دیالوگ', `<div class="dialog"><h3>حذف جلسه؟</h3><p>این جلسه و اثرش روی فاصلهٔ مرور حذف می‌شود. امکان بازگردانی نیست.</p><div class="dialog-actions"><button type="button" class="btn ghost">انصراف</button><button type="button" class="btn danger">حذف</button></div></div>`],
    ],
    [
      ['رادار در برابر میلهٔ افقی', radarCompare],
      ['چیپ‌ها', `<div class="state-row"><button type="button" class="chip" aria-pressed="true">امروز</button><button type="button" class="chip" aria-pressed="false">دیروز</button><button type="button" class="chip" aria-pressed="false">میانگین</button></div>`],
      ['فیلد', `<div class="field">${icon('search', 'ico sm')}<span>جست‌وجو</span></div>`],
      ['آیکون‌ها', `<div class="state-row icon-samples">${['timer', 'history', 'chart', 'settings', 'sun', 'moon', 'plus', 'search', 'filter', 'more', 'check', 'close', 'play', 'pause', 'stop', 'save', 'download', 'sync'].map((name) => icon(name)).join('')}</div>`],
      ['حالت‌های تعاملی', states],
      ['اعلان', `<div class="snack">${icon('check', 'ico sm')}<span>جلسه ثبت شد · ۲۳ دقیقه برای فیزیک</span></div>`],
    ],
  ];
  const columnsHtml = columns.map((items) => `<div class="spec-column">${items.map(block).join('')}</div>`).join('');

  return `
    <div class="row-between baseline">
      <div class="section-title">اجزای مشترک</div>
      <div class="sub">جهت: ${DIRECTION_NAMES[direction] || direction} · <code class="token" dir="ltr">${direction}</code></div>
    </div>
    <div class="specimen-wrap">${columnsHtml}</div>`;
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

// The frame is a fixed desktop window at every text scale. At 200% the content
// grows inside it and the main region scrolls; the audit reports visible vs
// scroll-reachable content instead of letting the window become the page.
function renderScreen(screen, direction, theme, size = 'regular', tscale = 1, themeMode = 'system', width = null, height = null) {
  const widths = { compact: 1000, regular: 1366, wide: 1920 };
  const heights = { compact: 700, regular: 736, wide: 1080 };
  // An explicit size overrides the named preset, so the responsive audit can
  // sweep arbitrary window widths instead of trusting three fixed classes.
  const frameWidth = width || widths[size] || 1366;
  const frameHeight = height || heights[size] || 736;
  const activeLesson = 'ریاضی';
  const body = frameBody(direction, screen, SCREENS[screen](direction, themeMode), activeLesson, themeMode);
  // 150% reuses the 200% layout class set (same wrapping rules, which already
  // collapse fixed two-column rows); only the multiplier changes.
  const tscales = { 1: '', 1.5: 'ts-2 ts-15', 2: 'ts-2' };
  return `<div class="frame d-${direction} t-${theme} sz-${size} ${tscales[tscale] || ''}" data-screen="${screen}" data-direction="${direction}" data-theme="${theme}" data-theme-mode="${themeMode}" data-size="${size}" data-tscale="${tscale}" style="width:${frameWidth}px;height:${frameHeight}px">${body}</div>`;
}

window.renderScreen = renderScreen;
window.SCREEN_NAMES = Object.keys(SCREENS);

function parseRgb(value) {
  const hex = value.trim().match(/^#([\da-f]{3}|[\da-f]{6})$/i);
  if (hex) {
    const digits = hex[1].length === 3 ? [...hex[1]].map((digit) => digit + digit).join('') : hex[1];
    return [0, 2, 4].map((index) => Number.parseInt(digits.slice(index, index + 2), 16));
  }
  const rgb = value.match(/[\d.]+/g);
  return rgb ? rgb.slice(0, 3).map(Number) : null;
}

function relativeLuminance(color) {
  const channels = parseRgb(color);
  if (!channels) return null;
  const [red, green, blue] = channels.map((channel) => {
    const srgb = channel / 255;
    return srgb <= 0.04045 ? srgb / 12.92 : ((srgb + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * red + 0.7152 * green + 0.0722 * blue;
}

window.measureContrastTables = (root = document) => {
  const results = [];
  root.querySelectorAll('.frame[data-screen="specimen"]').forEach((frame) => {
    const tokens = getComputedStyle(frame);
    const backgroundLuminance = relativeLuminance(tokens.getPropertyValue('--bg'));
    frame.querySelectorAll('[data-swatch]').forEach((swatch) => {
      const name = swatch.dataset.swatch;
      const value = tokens.getPropertyValue(`--${name}`).trim();
      const colorLuminance = relativeLuminance(value);
      swatch.querySelector('[data-fill]').style.backgroundColor = value;
      if (colorLuminance !== null && backgroundLuminance !== null) {
        const ratio = (Math.max(colorLuminance, backgroundLuminance) + 0.05) / (Math.min(colorLuminance, backgroundLuminance) + 0.05);
        swatch.querySelector('[data-ratio]').textContent = `${ratio.toFixed(2)}:1`;
      }
    });
    frame.querySelectorAll('[data-contrast-row]').forEach((row) => {
      const foregroundLuminance = relativeLuminance(tokens.getPropertyValue(`--${row.dataset.fg}`));
      const pairBackgroundLuminance = relativeLuminance(tokens.getPropertyValue(`--${row.dataset.bg}`));
      if (foregroundLuminance === null || pairBackgroundLuminance === null) return;
      const ratio = (Math.max(foregroundLuminance, pairBackgroundLuminance) + 0.05) / (Math.min(foregroundLuminance, pairBackgroundLuminance) + 0.05);
      const passed = ratio >= 4.5;
      row.querySelector('[data-contrast-value]').textContent = `${ratio.toFixed(2)}:1`;
      row.querySelector('[data-contrast-aa]').textContent = passed ? 'AA' : 'کمتر';
      row.dataset.measuredRatio = ratio.toFixed(4);
      row.dataset.aa = String(passed);
      results.push({
        direction: frame.dataset.direction,
        theme: frame.dataset.theme,
        role: row.cells[0].textContent,
        foreground: row.dataset.fg,
        background: row.dataset.bg,
        ratio: Number(ratio.toFixed(4)),
        aa: passed,
      });
    });
  });
  return results;
};
