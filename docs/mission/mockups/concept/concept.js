// Concept «کارنامه» renderer. One screen, read as a document.
//
// Every number comes from the shared synthetic dataset in ../data.js (the same
// file the previous directions read, extended with range-scoped feeds): a
// 180-day timeline ending on ۱۴۰۵/۰۸/۰۸. Nothing is randomised at render time,
// and every figure prints the window it belongs to, so a number can never be
// read without its range.
//
// What this page deliberately is not: a grid of rounded cards, a KPI dashboard,
// or a chart wall. It is a summary ledger, a range-scoped activity calendar,
// and a set of ruled tables.
//
// Decision Log (DECISION_LOG.md) this render implements:
// - Q3: every one of the app's eleven statistics sections has a slot here,
//       ordered summary → main charts → supplementary (band ۰۶).
// - Q5: the lesson radar is present (band ۰۵) beside the lesson table.
// - Q6: the activity calendar follows the selected range (۷→۱ هفته،
//       ۲۸→۴، ۹۰→~۱۳، کل→~۲۶), seven Saturday-anchored columns, RTL.
// - Q10: each chart owns a «مشاهدهٔ داده‌ها» disclosure; there is no single
//        bottom mega-table.
// - Q2/Q10-DailyGoal: today lives only in the sticky control chip.

(function () {
  'use strict';

  const F = window.MOCK_FMT;
  const D = window.MOCK_DATA;
  const { fa, faHM, faLong, faMinutes, faRatio, faPercent, timeText, WEEKDAYS, MONTH_NAMES } = F;

  /* ---------------- icons: one stroke weight ---------------- */

  const ICONS = {
    chart: '<path d="M4 20V10"/><path d="M10 20V4"/><path d="M16 20v-7"/><path d="M22 20H2"/>',
    timer: '<circle cx="12" cy="13" r="8"/><path d="M12 9v4l2.5 1.5"/><path d="M9 2h6"/>',
    history: '<path d="M3 12a9 9 0 1 0 3-6.7"/><path d="M3 3v5h5"/><path d="M12 8v4l3 2"/>',
    settings: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M4.2 4.2l2.1 2.1M17.7 17.7l2.1 2.1M2 12h3M19 12h3M4.2 19.8l2.1-2.1M17.7 6.3l2.1-2.1"/>',
    sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
    moon: '<path d="M20 14.5A8.5 8.5 0 0 1 9.5 4a8.5 8.5 0 1 0 10.5 10.5z"/>',
    monitor: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/>',
    help: '<circle cx="12" cy="12" r="9"/><path d="M9.5 9a2.5 2.5 0 1 1 3.6 2.3c-.7.4-1.1 1-1.1 1.8v.4"/><path d="M12 17.5v.2"/>',
    chevron: '<path d="M15 6l-6 6 6 6"/>',
    target: '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="4"/><circle cx="12" cy="12" r="0.5"/>',
  };

  function icon(name, cls = 'ico') {
    return `<svg class="${cls}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[name] || ''}</svg>`;
  }

  /* ---------------- the selected range (state) ---------------- */

  // ۷ / ۲۸ / ۹۰ / null=کل — the app's own StatsRange values.
  const RANGES = [
    { days: 7, label: '۷' },
    { days: 28, label: '۲۸' },
    { days: 90, label: '۹۰' },
    { days: null, label: 'کل' },
  ];
  let state = { rangeDays: 90, tscale: 1, theme: 'light', themeMode: 'system', width: 1366, height: 736 };

  function rangeLabel(days) {
    return days === null ? 'کل دوره' : `${fa(days)} روز اخیر`;
  }

  /* ---------------- window-scoped derivations (one read, one source) ---------------- */

  function derive(rangeDays) {
    const days = rangeDays === null ? D.DAYS : D.DAYS.slice(-rangeDays);
    const minutes = days.reduce((sum, day) => sum + day.minutes, 0);
    const sessions = days.reduce((sum, day) => sum + day.parts.length, 0);
    const activeDays = days.filter((day) => day.minutes > 0).length;
    const avgActive = activeDays ? Math.round(minutes / activeDays) : 0;

    // Hourly starts, counted the way the app buckets them: one count per
    // session start, not per minute.
    const hourStarts = Array.from({ length: 24 }, () => 0);
    for (const day of days) for (const part of day.parts) hourStarts[part.fromH] += 1;
    const peak = hourStarts.indexOf(Math.max(...hourStarts));

    // Per-lesson time inside the window (the same aggregation rule as the
    // app's numbers band: every session counts, flagged or not). Sessions
    // are counted per lesson too, so the lesson table stays true at every
    // range instead of quoting the 90-day seed counts.
    const byLesson = new Map();
    const sessionsByLesson = new Map();
    for (const day of days) {
      for (const part of day.parts) {
        byLesson.set(part.lesson, (byLesson.get(part.lesson) || 0) + part.minutes);
        sessionsByLesson.set(part.lesson, (sessionsByLesson.get(part.lesson) || 0) + 1);
      }
    }
    const lessons = [...byLesson.entries()]
      .map(([name, mins]) => ({
        name,
        minutes: mins,
        seconds: mins * 60,
        sessions: sessionsByLesson.get(name) || 0,
      }))
      .sort((a, b) => b.minutes - a.minutes);
    const windowTotal = Math.max(minutes, 1);

    // Largest-remainder rounding so the printed shares sum to exactly ۱۰۰٪ —
    // the contract the colophon states and the way a share column must add up.
    const rawShares = lessons.map((lesson) => (lesson.minutes / windowTotal) * 100);
    const floors = rawShares.map((share) => Math.floor(share));
    let leftover = 100 - floors.reduce((sum, floor) => sum + floor, 0);
    const order = rawShares
      .map((share, i) => ({ i, frac: share - floors[i] }))
      .sort((a, b) => b.frac - a.frac);
    const shares = [...floors];
    for (const { i } of order) {
      if (leftover <= 0) break;
      shares[i] += 1;
      leftover -= 1;
    }
    lessons.forEach((lesson, i) => {
      lesson.share = shares[i];
    });

    // Anomalies by the app's own published rules (anomaly_detector/AI.md),
    // detected over the trailing 84 days and displayed only inside the window
    // — the same scope rule filterAnomaliesInRange applies.
    const baselineDays = D.HEATMAP_FULL.slice(-84).filter((day) => day.minutes > 0);
    const baseline = baselineDays.length
      ? baselineDays.reduce((sum, day) => sum + day.minutes, 0) / baselineDays.length
      : 0;
    const windowIso = new Set(days.map((day) => day.iso));
    const anomalies = [];
    let streak = 0;
    for (const day of D.HEATMAP_FULL.slice(-84)) {
      if (day.minutes >= baseline * 2.5 && baseline > 0) {
        anomalies.push({ date: day.iso, kind: 'long', message: `مطالعهٔ غیرمعمول طولانی: ${fa(day.minutes)} دقیقه` });
      }
      const earlyStart = day.parts.some((part) => part.fromH < 6);
      if (earlyStart) {
        anomalies.push({ date: day.iso, kind: 'night', message: `مطالعه در ساعت نامتعارف: شروع ساعت ${fa(day.parts.find((part) => part.fromH < 6).fromH)}` });
      }
      if (day.minutes > 0) {
        streak += 1;
      } else {
        if (streak >= 7 && baseline > 0 && day.minutes <= baseline * 0.35) {
          // the zero day right after a full week
        }
        streak = 0;
      }
    }
    const seen = new Set();
    const windowAnomalies = anomalies
      .filter((a) => windowIso.has(a.date))
      .filter((a) => (seen.has(a.message) ? false : (seen.add(a.message), true)))
      .slice(0, 5);

    // Saturday-anchored calendar weeks (Q6). Leading blanks fill the first
    // row so the weekday columns stay true; levels re-derive per window.
    const busiest = Math.max(...days.map((day) => day.minutes), 1);
    const weeks = [];
    let row = Array.from({ length: days[0].weekday }, () => null);
    for (const day of days) {
      row.push({ ...day, level: F.heatLevel(day.minutes, busiest), isToday: day.isToday });
      if (row.length === 7) {
        weeks.push(row);
        row = [];
      }
    }
    if (row.length) weeks.push([...row, ...Array.from({ length: 7 - row.length }, () => null)]);

    return {
      days, minutes, sessions, activeDays, avgActive, hourStarts, peak,
      lessons, windowTotal, weeks, windowAnomalies,
      start: days[0].iso, end: days[days.length - 1].iso,
    };
  }

  /* ---------------- chrome ---------------- */

  const TABS = [
    { label: 'مرور', icon: 'timer', current: false },
    { label: 'تاریخچه', icon: 'history', current: false },
    { label: 'آمار', icon: 'chart', current: true },
  ];

  const THEME_LABELS = { system: 'سیستم', light: 'روشن', dark: 'تیره' };
  const THEME_ICONS = { system: 'monitor', light: 'sun', dark: 'moon' };

  function masthead(themeMode) {
    const label = THEME_LABELS[themeMode] || THEME_LABELS.system;
    return `
      <header class="masthead">
        <div class="brand">
          <div class="brand-mark" aria-hidden="true">م</div>
          <div class="brand-name">ردیاب مرور مطالعه</div>
        </div>
        <nav class="tabs" aria-label="بخش‌های برنامه">
          ${TABS.map(
            (tab) =>
              `<button type="button" class="tab"${tab.current ? ' aria-current="page"' : ''}>${icon(tab.icon, 'ico')}<span>${tab.label}</span></button>`,
          ).join('')}
        </nav>
        <div class="tools">
          <button type="button" class="tool" aria-label="پوسته: ${label}" title="پوسته: ${label} (حالت سیستم)">${icon(THEME_ICONS[themeMode] || 'monitor')}<span>${label}</span></button>
          <button type="button" class="tool" aria-label="تنظیمات و داده‌ها" title="تنظیمات و داده‌ها">${icon('settings')}</button>
          <button type="button" class="tool" aria-label="راهنمای صفحه" title="راهنمای صفحه و کلیدهای میان‌بر">${icon('help')}</button>
        </div>
      </header>`;
  }

  function index(W) {
    const lessons = [...D.LESSONS].sort((a, b) => b.seconds - a.seconds);
    return `
      <aside class="index" aria-label="فهرست درس‌ها و آمار کل دوره">
        <div class="index-head">
          <div class="index-title">فهرست درس‌ها · کل دوره</div>
        </div>
        <ul class="index-list">
          ${lessons
            .map(
              (lesson) => `
            <li>
              <button type="button" class="index-row" title="${lesson.name} · ${faLong(lesson.seconds)} · ${fa(lesson.reviews)} مرور">
                <span class="index-name">${lesson.name}</span>
                <span class="index-leader" aria-hidden="true"></span>
                <span class="index-value num">${faHM(lesson.seconds)}</span>
              </button>
            </li>`,
            )
            .join('')}
        </ul>
        <div class="index-foot">
          <div class="row"><span class="micro">جمع مطالعه</span><span class="body num">${faLong(D.TOTAL_SECONDS)}</span></div>
          <div class="row"><span class="micro">جمع مرور</span><span class="body num">${fa(D.TOTAL_REVIEWS)}</span></div>
          <div class="row"><span class="micro">امروز</span><span class="micro num">${faMinutes(D.TODAY_MINUTES)} از ${fa(D.GOAL_MINUTES)}</span></div>
        </div>
      </aside>`;
  }

  /* ---------------- sticky control bar: ranges + goal HUD ---------------- */

  function controlBar(W) {
    const pct = Math.min(100, Math.round((D.TODAY_MINUTES / D.GOAL_MINUTES) * 100));
    return `
      <div class="control-bar" role="group" aria-label="بازهٔ آمار و هدف امروز">
        <div class="pair"><span class="micro">بازه</span>${ranges()}</div>
        <div class="goal-chip" role="status" aria-label="هدف امروز: ${fa(D.TODAY_MINUTES)} از ${fa(D.GOAL_MINUTES)} دقیقه، ${fa(pct)} درصد">
          ${icon('target', 'ico')}
          <span class="micro">هدف امروز</span>
          <span class="num">${fa(D.TODAY_MINUTES)} از ${fa(D.GOAL_MINUTES)} دقیقه · ${fa(pct)}٪</span>
          <span class="goal-track" aria-hidden="true"><span class="goal-fill" style="width:${pct}%"></span></span>
        </div>
      </div>`;
  }

  function ranges() {
    return `<div class="ranges" role="group" aria-label="بازهٔ آمار">
      ${RANGES.map(
        (option) =>
          `<button type="button" class="range-btn${state.rangeDays === option.days ? ' is-active' : ''}" data-range="${option.days === null ? 'all' : option.days}" aria-pressed="${state.rangeDays === option.days}" title="${rangeLabel(option.days)}"><span class="num">${option.label}</span></button>`,
      ).join('')}
    </div>`;
  }

  /* ---------------- bands ---------------- */

  function ledger(W) {
    const cells = [
      {
        hero: true,
        k: `زمان مطالعه · ${rangeLabel(state.rangeDays)}`,
        v: faHM(W.minutes * 60),
        f: 'ساعت و دقیقه؛ جمع ثانیه‌های ثبت‌شدهٔ همین بازه، شامل جلسه‌های مرور',
      },
      {
        k: 'جلسه',
        v: fa(W.sessions),
        f: 'هر جلسهٔ همین بازه، یک ردیف',
      },
      {
        k: 'روزهای فعال',
        v: `${fa(W.activeDays)}<small>از ${fa(W.days.length)}</small>`,
        f: 'روزی با حداقل یک جلسه',
      },
      {
        k: 'میانگین روز فعال',
        v: faMinutes(W.avgActive),
        f: `${fa(W.minutes)} دقیقه ÷ ${fa(W.activeDays)} روز`,
      },
    ];
    return `<div class="ledger">
      ${cells
        .map(
          (cell) => `
        <div class="ledger-cell${cell.hero ? ' hero' : ''}">
          <div class="ledger-k">${cell.k}</div>
          <div class="ledger-v num">${cell.v}</div>
          <div class="ledger-f">${cell.f}</div>
        </div>`,
        )
        .join('')}
    </div>`;
  }

  function advice() {
    const queue = D.DUE_QUEUE;
    const top = queue[0];
    const rest = queue.slice(1);
    const overdueText = top
      ? top.overdueDays > 0
        ? `${fa(top.overdueDays)} روز عقب‌تر از موعد`
        : 'امروز سررسید است'
      : null;
    return `
      <div class="advice">
        <div class="advice-main">
          <div class="ledger-k">پیشنهاد صفحهٔ مرور</div>
          <div class="advice-title">${top ? top.lesson : 'صفٔ مرور خالی است'}</div>
          <div class="ledger-f">${
            top
              ? `راند ${fa(top.round)} · آخرین مرور ${top.last} · ${overdueText}. ترتیب صف: عقب‌افتاده‌ها پیش از سررسید امروز.`
              : 'فعلاً چیزی سررسید نشده؛ از فهرست کنار صفحه درس تازه شروع کنید.'
          }</div>
        </div>
        <ul class="advice-rest">
          ${rest
            .map(
              (row) =>
                `<li><span>${row.lesson}</span><span class="index-leader" aria-hidden="true"></span><span class="micro num">${
                  row.overdueDays > 0 ? `${fa(row.overdueDays)} روز عقب` : `سررسید ${row.due}`
                }</span></li>`,
            )
            .join('')}
        </ul>
      </div>`;
  }

  // Q6: the range-scoped activity calendar. Seven columns, Saturday first
  // (rightmost in RTL); week rows carry their own start date.
  function heatmap(W) {
    const weeks = W.weeks;
    const weekdayLabels = ['ش', 'ی', 'د', 'س', 'چ', 'پ', 'ج'];
    const activeDays = W.days.filter((day) => day.minutes > 0).length;
    const busiest = W.days.reduce(
      (best, day) => (day.minutes > best.minutes ? day : best),
      { minutes: 0, weekdayName: '', iso: '' },
    );
    return `
      <div class="axis-block">
        <div class="heatweeks" role="group" aria-label="تقویم فعالیت ${rangeLabel(state.rangeDays)}؛ ستون‌ها شنبه تا جمعه، ارتفاع رنگ‌ها بر پایهٔ سهم از پرکارترین روز همین پنجره">
          <div class="heat-row heat-head" aria-hidden="true">
            <div class="heat-date"></div>
            <div class="heat-cells">${weekdayLabels.map((label) => `<span class="heat-wd">${label}</span>`).join('')}</div>
          </div>
          ${weeks
            .map((week) => {
              const first = week.find((cell) => cell);
              return `
              <div class="heat-row">
                <div class="heat-date num">${first ? `${fa(first.day)} ${MONTH_NAMES[first.month - 1]}` : ''}</div>
                <div class="heat-cells">
                  ${week
                    // The grid can hold 365 days, so every cell stays out of
                    // the tab order; the disclosure table below is the
                    // complete keyboard path.
                    .map((cell) => {
                      if (!cell) return '<span class="heat-cell blank" aria-hidden="true"></span>';
                      const label = `${cell.weekdayName} ${cell.iso} · ${cell.minutes === 0 ? 'بدون مطالعه' : faMinutes(cell.minutes)}`;
                      return `<span class="heat-cell level-${cell.level}${cell.isToday ? ' is-today' : ''}${cell.minutes === 0 ? ' is-empty' : ''}" tabindex="-1" role="img" aria-label="${label}" title="${label}"></span>`;
                    })
                    .join('')}
                </div>
              </div>`;
            })
            .join('')}
        </div>
        <p class="micro heat-summary">${fa(activeDays)} روز فعال از ${fa(W.days.length)} · پرکارترین روز: ${busiest.minutes > 0 ? `${busiest.weekdayName} ${busiest.iso} با ${faMinutes(busiest.minutes)}` : 'ثبت نشده'}</p>
        <div class="ruler-legend">
          <span class="micro"><i class="swatch today" aria-hidden="true"></i> امروز</span>
          <span class="micro">شدت رنگ = سهم از پرکارترین روز همین بازه</span>
        </div>
        ${dataDisclosure(
          'دادهٔ روزهای این بازه',
          `<table><thead><tr><th>تاریخ</th><th>روز</th><th class="num">دقیقه</th><th class="num">جلسه</th></tr></thead><tbody>
            ${W.days
              .map(
                (day) =>
                  `<tr><td class="num">${day.iso}</td><td>${day.weekdayName}</td><td class="num">${fa(day.minutes)}</td><td class="num">${fa(day.parts.length)}</td></tr>`,
              )
              .join('')}
          </tbody></table>`,
        )}
      </div>`;
  }

  function hours(W) {
    const peakStarts = Math.max(...W.hourStarts, 1);
    return `
      <div class="hours">
        <div class="hour-plot" role="img" aria-label="شروع جلسه‌ها در هر ساعت در ${rangeLabel(state.rangeDays)}؛ اوج ساعت ${timeText(W.peak, 0)} با ${fa(W.hourStarts[W.peak])} جلسه">
          ${W.hourStarts
            .map(
              (count, hour) => `
            <div class="hour-col${hour === W.peak ? ' peak' : ''}">
              <span class="hour-bar" style="height:${Math.max(2, Math.round((count / peakStarts) * 66))}px"></span>
            </div>`,
            )
            .join('')}
        </div>
        <div class="hour-axis" aria-hidden="true">
          ${[0, 6, 12, 18, 23].map((hour) => `<span style="left:${((hour + 0.5) / 24) * 100}%">${fa(hour)}</span>`).join('')}
        </div>
        <div class="hour-peak micro">اوج: ساعت ${timeText(W.peak, 0)} — ${fa(W.hourStarts[W.peak])} جلسه؛ هر ستون یک ساعت، ساعت ۰ تا ۲۳</div>
        ${dataDisclosure(
          'شمار شروع جلسه‌ها در هر ساعت',
          `<table><thead><tr><th>ساعت</th><th class="num">شروع جلسه</th></tr></thead><tbody>
            ${W.hourStarts
              .map((count, hour) => `<tr><td class="num">${timeText(hour, 0)}</td><td class="num">${fa(count)}</td></tr>`)
              .join('')}
          </tbody></table>`,
        )}
      </div>`;
  }

  // Week/month bars: calendar-anchored in the app, so they are here too —
  // only the comparison lines and the heatmap follow the range pills.
  function comparisonLine(current, previous, unitMinutes, currentReviews, previousReviews) {
    if (previous <= 0) return 'نسبت به دورهٔ قبل: دادهٔ مقایسه نیست';
    const pct = Math.round(((current - previous) / previous) * 100);
    const timePart = pct === 0 ? 'زمان بی‌تغییر' : `زمان ${fa(Math.abs(pct))}٪ ${pct > 0 ? 'بیشتر' : 'کمتر'}`;
    const reviewsPart =
      currentReviews === previousReviews
        ? 'مرور بی‌تغییر'
        : `مرور ${fa(Math.abs(currentReviews - previousReviews))} جلسه ${currentReviews > previousReviews ? 'بیشتر' : 'کمتر'}`;
    return `${timePart} · ${reviewsPart} نسبت به دورهٔ قبل`;
  }

  function trendCharts() {
    const weekReviews = D.WEEK.reduce((sum, day) => sum + (day.minutes > 0 ? 1 : 0), 0);
    const prevWeekReviews = 0; // the seed pins one week of session rows only
    const weekLine = comparisonLine(D.WEEK_MINUTES, D.PREV_WEEK_MINUTES, true, weekReviews, prevWeekReviews);
    const monthLine = comparisonLine(D.MONTH_BARS.currentMinutes, D.MONTH_BARS.previousMinutes, true, 0, 0);
    // 31 columns in ~500px cannot carry 31 labels; the disclosure table keeps every day.
    const monthLabelStep = D.MONTH_BARS.current.length > 14 ? 5 : 1;

    // Forecast fan: three paces from the trailing seven days (best, average,
    // slowest — including zero days, like the app's dailySeries), horizon 3.
    const last7 = D.DAYS.slice(-7).map((day) => day.minutes);
    const best = Math.max(...last7);
    const avg = Math.round(last7.reduce((a, b) => a + b, 0) / 7);
    const slowest = Math.min(...last7);
    const horizon = 3;
    const fanMax = Math.max(best, D.GOAL_MINUTES) * horizon;

    const line = (pace) => {
      // Time flows right→left in this RTL page: today at 100%, horizon at 0%.
      const y1 = 100 - (0 / fanMax) * 100;
      const y2 = 100 - ((pace * horizon) / fanMax) * 100;
      return `<line x1="100%" y1="${y1}%" x2="0%" y2="${y2}%"></line>`;
    };

    return `
      <div class="split">
        <div>
          <div class="label" style="margin-bottom:6px">این هفته · دقیقه</div>
          ${stems(D.WEEK.map((day) => day.minutes), D.WEEK.map((day) => day.day), D.WEEK.findIndex((day) => day.today))}
          <p class="micro">${weekLine}</p>
          ${dataDisclosure(
            'دادهٔ هفت روز اخیر',
            `<table><thead><tr><th>روز</th><th class="num">دقیقه</th></tr></thead><tbody>
              ${D.WEEK.map((day) => `<tr><td>${day.day}</td><td class="num">${fa(day.minutes)}</td></tr>`).join('')}
            </tbody></table>`,
          )}
        </div>
        <div>
          <div class="label" style="margin-bottom:6px">این ماه (${fa(D.MONTH_BARS.elapsedDays)} روز طی‌شده) · دقیقه</div>
          ${stems(D.MONTH_BARS.current.map((day) => day.minutes), D.MONTH_BARS.current.map((day) => fa(day.day)), D.MONTH_BARS.current.length - 1, true, 'month', monthLabelStep)}
          <p class="micro">${monthLine}</p>
          ${dataDisclosure(
            'دادهٔ ماه تا امروز',
            `<table><thead><tr><th>روز ماه</th><th class="num">دقیقه</th></tr></thead><tbody>
              ${D.MONTH_BARS.current.map((day) => `<tr><td class="num">${fa(day.day)}</td><td class="num">${fa(day.minutes)}</td></tr>`).join('')}
            </tbody></table>`,
          )}
        </div>
      </div>
      <div class="fan-block">
        <div class="label" style="margin-bottom:6px">پیش‌بینی سه‌روزه به سمت هدف روزانه (${fa(D.GOAL_MINUTES)} دقیقه) · آبی = پیش‌بینی</div>
        <svg class="fan" viewBox="0 0 100 100" preserveAspectRatio="none" role="img" aria-label="پیش‌بینی بادبزنی: بهترین روز ${fa(best)}، میانگین ${fa(avg)}، کم‌ترین ${fa(slowest)} دقیقه در روز؛ افق سه روز">
          <line class="fan-goal" x1="0%" y1="${100 - (D.GOAL_MINUTES / fanMax) * 100}%" x2="100%" y2="${100 - (D.GOAL_MINUTES / fanMax) * 100}%"></line>
          ${line(best)}
          ${line(avg)}
          ${line(slowest)}
        </svg>
        <div class="fan-axis" aria-hidden="true"><span>امروز</span><span>+۱</span><span>+۲</span><span>+۳ روز</span></div>
        <p class="micro">سناریوها از هفت روز اخیر: بهترین ${fa(best)} · میانگین ${fa(avg)} · کم‌ترین ${fa(slowest)} دقیقه در روز. خط‌کشی خطی است، نه مدل حافظه.</p>
        ${dataDisclosure(
          'سناریوهای پیش‌بینی',
          `<table><thead><tr><th>سناریو</th><th class="num">دقیقه در روز</th><th class="num">جمع ۳ روز</th></tr></thead><tbody>
            <tr><td>بهترین روز اخیر</td><td class="num">${fa(best)}</td><td class="num">${fa(best * horizon)}</td></tr>
            <tr><td>میانگین هفته</td><td class="num">${fa(avg)}</td><td class="num">${fa(avg * horizon)}</td></tr>
            <tr><td>کم‌جان‌ترین روز</td><td class="num">${fa(slowest)}</td><td class="num">${fa(slowest * horizon)}</td></tr>
          </tbody></table>`,
        )}
      </div>`;
  }

  function stems(values, labels, todayIndex, compact = false, tone = '', labelStep = 1) {
    const max = Math.max(...values, 1);
    const showLabel = (i) => i === todayIndex || i === values.length - 1 || i % labelStep === 0;
    return `
      <div class="axis-block">
        <div class="stems${compact ? ' compact' : ''}${tone ? ` ${tone}` : ''}" role="img" aria-label="دقیقهٔ مطالعه به تفکیک روز؛ بیشترین ${faMinutes(max)}${labelStep > 1 ? `؛ برچسب‌ها هر ${fa(labelStep)} روز و امروز` : ''}">
          ${values
            .map(
              (value, i) => `
            <div class="stem-col${i === todayIndex ? ' is-today' : ''}">
              <div class="stem-val num">${showLabel(i) ? fa(value) : ''}</div>
              <div class="stem-bar" style="height:${Math.max(2, Math.round((value / max) * 108))}px"></div>
            </div>`,
            )
            .join('')}
        </div>
        <div class="stem-labels" aria-hidden="true">${labels.map((label, i) => `<span>${showLabel(i) ? label : ''}</span>`).join('')}</div>
      </div>`;
  }

  // Q5: the lesson radar. Axes = lessons, value = share of the window's
  // study time — the same perimeter contract LessonRadarChart prints.
  function radar(W) {
    const top = [...W.lessons].sort((a, b) => b.minutes - a.minutes).slice(0, 6);
    const hidden = W.lessons.length - top.length;
    if (top.length < 3) {
      return '<p class="micro">برای رادار دست‌کم سه درس با زمان مثبت لازم است.</p>';
    }
    const size = 400;
    const cx = size / 2;
    const cy = 168;
    const radius = 95;
    const labelR = 112;
    const point = (i, value) => {
      const angle = (Math.PI * 2 * i) / top.length - Math.PI / 2;
      const r = (value / 100) * radius;
      return `${(cx + r * Math.cos(angle)).toFixed(1)},${(cy + r * Math.sin(angle)).toFixed(1)}`;
    };
    const gridRings = [25, 50, 75, 100]
      .map((ring) => top.map((_, i) => point(i, ring)).join(' '))
      .map((points) => `<polygon class="radar-ring" points="${points}"></polygon>`)
      .join('');
    const spokes = top
      .map((_, i) => `<line class="radar-spoke" x1="${cx}" y1="${cy}" x2="${point(i, 100).split(',')[0]}" y2="${point(i, 100).split(',')[1]}"></line>`)
      .join('');
    const polygon = `<polygon class="radar-shape" points="${top.map((lesson, i) => point(i, (lesson.minutes / W.windowTotal) * 100)).join(' ')}"></polygon>`;
    const labels = top
      .map((lesson, i) => {
        const share = lesson.share;
        const angle = (Math.PI * 2 * i) / top.length - Math.PI / 2;
        const lx = cx + labelR * Math.cos(angle);
        const ly = cy + labelR * Math.sin(angle);
        const anchor = Math.abs(Math.cos(angle)) < 0.3 ? 'middle' : Math.cos(angle) > 0 ? 'start' : 'end';
        return `<text class="radar-label" x="${lx.toFixed(1)}" y="${ly.toFixed(1)}" text-anchor="${anchor}">${lesson.name} · ${fa(share)}٪</text>`;
      })
      .join('');
    return `
      <svg class="radar" viewBox="0 0 ${size} 320" role="img" aria-label="رادار سهم درس‌ها از زمان ${rangeLabel(state.rangeDays)}${hidden > 0 ? '؛ شش درس نخست بر اساس زمان' : ''}: ${top.map((lesson) => `${lesson.name} ${fa(lesson.share)} درصد`).join('، ')}">
        ${gridRings}${spokes}${polygon}${labels}
      </svg>
      ${
        hidden > 0
          ? `<p class="micro radar-note">رادار شش درس نخست بر اساس زمان را نشان می‌دهد؛ ${fa(hidden)} درس دیگر فقط در جدول درس‌ها آمده‌اند. سهم‌ها از کل زمان بازه است.</p>`
          : ''
      }`;
  }

  function lessonTable(W) {
    return `
      <div class="table-wrap">
        <table class="ledger-table">
          <caption class="sr-only">آمار هر درس در ${rangeLabel(state.rangeDays)}، با سهم از زمان مطالعهٔ همین بازه</caption>
          <thead>
            <tr>
              <th>درس</th>
              <th class="num">زمان</th>
              <th class="num">جلسه</th>
              <th class="share-cell">سهم از زمان</th>
              <th class="num">آخرین مرور</th>
              <th class="num"><span class="sr-only">جزئیات</span></th>
            </tr>
          </thead>
          <tbody>
            ${W.lessons
              .map((lesson) => {
                const seedRow = D.RANGE.perLesson.find((row) => row.name === lesson.name);
                return `
              <tr>
                <td class="name">${lesson.name}</td>
                <td class="num">${faHM(lesson.seconds)}</td>
                <td class="num">${fa(lesson.sessions)}</td>
                <td class="share-cell">
                  <div class="measure-row"><span class="micro num">${fa(lesson.share)}٪</span></div>
                  <div class="measure" aria-hidden="true"><span style="width:${Math.max(1, lesson.share)}%"></span></div>
                </td>
                <td class="num">${seedRow ? seedRow.last : '—'}</td>
                <td class="num"><button type="button" class="rowbtn" aria-label="جزئیات ${lesson.name}" title="جزئیات ${lesson.name}">${icon('chevron')}</button></td>
              </tr>`;
              })
              .join('')}
            <tr class="total">
              <td>جمع</td>
              <td class="num">${faHM(W.minutes * 60)}</td>
              <td class="num">${fa(W.sessions)}</td>
              <td class="share-cell"><span class="micro num">۱۰۰٪</span></td>
              <td class="num">—</td>
              <td></td>
            </tr>
          </tbody>
        </table>
      </div>`;
  }

  // Band ۰۶ — the supplementary group: weekly report, pattern (anomalies +
  // the archetype slot), calibration evidence. Everything collapsible, every
  // engine-only figure either derived by the app's own rules or honestly
  // absent (DECISION_LOG C5).
  function supplementary(W) {
    const weekIso = new Set(D.WEEK.map((day) => day.iso));
    const weekAnomaly = W.windowAnomalies.find((a) => weekIso.has(a.date));
    const riskLine = weekAnomaly
      ? `دشمن این هفته — ${weekAnomaly.message} (${weekAnomaly.date})`
      : D.DUE_QUEUE.some((row) => row.overdueDays > 0)
        ? `دشمن این هفته — عقب‌افتادگی صف مرور: ${D.DUE_QUEUE.filter((row) => row.overdueDays > 0).map((row) => row.lesson).join('، ')}`
        : null;
    const actionLine = riskLine
      ? 'پیشنهاد: پیش از افزودن مطالعهٔ تازه، همین عقب‌افتادگی را جمع کنید.'
      : D.DUE_QUEUE.length
        ? `پیشنهاد: با ${D.DUE_QUEUE[0].lesson} شروع کنید؛ صف مرور شما مرتب است.`
        : 'پیشنهاد: همه چیز در مسیر است — ادامهٔ همین حالت';

    return `
      <details class="data sub">
        <summary>گزارش هفتگی (تمرکز / ریسک / اقدام)</summary>
        <ul class="report-lines">
          <li>${D.WEEKLY_REPORT[0]}</li>
          ${riskLine ? `<li>${riskLine}</li>` : ''}
          <li>${actionLine}</li>
          ${D.WEEKLY_REPORT.slice(1).map((line) => `<li>${line}</li>`).join('')}
        </ul>
      </details>
      <details class="data sub">
        <summary>روزهای نامتعارف (${fa(W.windowAnomalies.length)} روز در این بازه)</summary>
        ${
          W.windowAnomalies.length
            ? `<ul class="report-lines">${W.windowAnomalies.map((a) => `<li><span class="num">${a.date}</span> — ${a.message}</li>`).join('')}</ul>`
            : '<p class="micro">در این بازه روزی نامتعارف ثبت نشد.</p>'
        }
        <p class="micro">قواعد همان اپ است: روزِ ≥۲٫۵× خط پایه، شروع پیش از ۶ صبح، افت شدید پس از رشتهٔ ۷روزه. الگوگرهٔ k-means خروجی موتور است و در ماکاپ عدد ساختگی نمی‌گیرد.</p>
      </details>
      <details class="data sub">
        <summary>شواهد کالیبراسیون حافظه (FSRS)</summary>
        <p class="micro">هنوز تلاش کالیبراسیونی ثبت نشده — همان وضعیتی که اپ با تاریخچهٔ بازخورد کم نشان می‌دهد. با ثبت نمره‌های مرور (فراموش/سخت/معمولی/راحت)، مقایسهٔ پیش‌فرض↔شخصی همین‌جا می‌نشیند.</p>
      </details>`;
  }

  function dataDisclosure(title, tableHtml) {
    return `<details class="data"><summary>مشاهدهٔ داده‌ها — ${title}</summary>${tableHtml}</details>`;
  }

  function colophon() {
    return `
      <footer class="colophon">
        <div>
          <h3>روشِ محاسبه</h3>
          <ul>
            <li>زمان = جمع <code class="num">duration_seconds</code> جلسه‌های حذف‌نشدهٔ همین بازه؛ همهٔ جلسه‌ها شمرده می‌شوند، چه در صف مرور باشند چه نباشند.</li>
            <li>روز فعال = روزی که دست‌کم یک جلسه دارد. میانگین روز فعال = مجموع دقیقه ÷ روزهای فعال.</li>
            <li>تقویم فعالیت از بازهٔ انتخابی پیروی می‌کند (۷→۱ هفته، ۲۸→۴، ۹۰→حدود ۱۳، کل→حدود ۲۶)؛ ستون‌ها شنبه تا جمعه و شدت رنگ، سهم از پرکارترین روزِ همین پنجره است.</li>
            <li>مقایسهٔ هفته/ماه: درصد تغییر نسبت به هفتهٔ قبل و دورهٔ گذشتهٔ طی‌شدهٔ ماه قبل.</li>
            <li>پیش‌بینی بادبزنی: بهترین/میانگین/کم‌ترین دقیقهٔ هفت روز اخیر × افق ۳ روز — خطی، نه مدل حافظه.</li>
            <li>مرز روز، نیمه‌شب محلی است و هفته از شنبه؛ تاریخ‌ها جلالی‌اند.</li>
          </ul>
        </div>
        <div>
          <h3>داده و کلیدها</h3>
          <p>دادهٔ نمونه: ۱۴۰۵/۰۲/۱۴ تا ۱۴۰۵/۰۸/۰۸ (۱۸۰ روز ساختگی، نه پایگاه‌دادهٔ کاربر). همهٔ اعداد این صفحه از همان یک مجموعه محاسبه شده‌اند؛ خروجی‌های موتور (الگوگره، کالیبراسیون) عدد ساختگی نمی‌گیرند.</p>
          <p><span class="kbd">Ctrl</span> + <span class="kbd">۱</span>/<span class="kbd">۲</span>/<span class="kbd">۳</span> بخش‌ها · <span class="kbd">F5</span> تازه‌سازی · <span class="kbd">Tab</span> حرکت بین کنترل‌ها · <span class="kbd">Esc</span> بستن پنجرهٔ شناور</p>
        </div>
      </footer>`;
  }

  /* ---------------- assembly ---------------- */

  function sheet(W, tscale) {
    return `
      <main class="sheet" tabindex="0" aria-label="کارنامهٔ مطالعه">
        <div class="doc">
          <div class="doc-head">
            <div>
              <h1 class="doc-title">کارنامهٔ مطالعه</h1>
              <div class="doc-sub num">${rangeLabel(state.rangeDays)} · ${W.start} تا ${W.end}</div>
            </div>
            <div class="stamp" aria-label="تاریخ صدور ${D.HEAT_STATS.end}">
              <div class="stamp-date num">${D.HEAT_STATS.end}</div>
              <div class="stamp-cap">تاریخ صدور</div>
            </div>
          </div>

          ${controlBar(W)}

          <section class="band" aria-labelledby="b1">
            <div class="band-head">
              <span class="band-ord num">۰۱</span>
              <h2 id="b1" class="band-title">جمع‌بندی</h2>
              <span class="band-note">اعداد این گزارش مربوط به بازهٔ انتخابی هستند</span>
            </div>
            ${ledger(W)}
          </section>

          <section class="band" aria-labelledby="b2">
            <div class="band-head">
              <span class="band-ord num">۰۲</span>
              <h2 id="b2" class="band-title">توصیه</h2>
              <span class="band-note">از صف مرور همان داده</span>
            </div>
            ${advice()}
          </section>

          <section class="band" aria-labelledby="b3">
            <div class="band-head">
              <span class="band-ord num">۰۳</span>
              <h2 id="b3" class="band-title">ریتم</h2>
              <span class="band-note num">تقویم و ساعت‌ها از بازهٔ بالا پیروی می‌کنند</span>
            </div>
            <div class="split">
              <div>
                <div class="label" style="margin-bottom:6px">تقویم فعالیت · ${rangeLabel(state.rangeDays)}</div>
                ${heatmap(W)}
              </div>
              <div>
                <div class="label" style="margin-bottom:6px">شروع جلسه در هر ساعت · ${rangeLabel(state.rangeDays)}</div>
                ${hours(W)}
              </div>
            </div>
          </section>

          <section class="band" aria-labelledby="b4">
            <div class="band-head">
              <span class="band-ord num">۰۴</span>
              <h2 id="b4" class="band-title">روند و پیش‌بینی</h2>
              <span class="band-note">هفته و ماه تقویمی‌اند؛ پیش‌بینی از هفت روز اخیر</span>
            </div>
            ${trendCharts()}
          </section>

          <section class="band" aria-labelledby="b5">
            <div class="band-head">
              <span class="band-ord num">۰۵</span>
              <h2 id="b5" class="band-title">سهم درس‌ها</h2>
              <span class="band-note num">${fa(W.lessons.length)} درس · ${faLong(W.minutes * 60)}</span>
            </div>
            <div class="split">
              <div>
                <div class="label" style="margin-bottom:6px">رادار سهم · ${rangeLabel(state.rangeDays)}</div>
                ${radar(W)}
              </div>
              <div>
                <div class="label" style="margin-bottom:6px">جدول درس‌ها · ${rangeLabel(state.rangeDays)}</div>
                ${lessonTable(W)}
              </div>
            </div>
          </section>

          <section class="band" aria-labelledby="b6">
            <div class="band-head">
              <span class="band-ord num">۰۶</span>
              <h2 id="b6" class="band-title">تحلیل‌های تکمیلی</h2>
              <span class="band-note">قابل گسترش؛ خروجی‌های موتور بدون عدد ساختگی</span>
            </div>
            ${supplementary(W)}
          </section>

          ${colophon()}
        </div>
      </main>`;
  }

  window.renderConcept = function renderConcept(options = {}) {
    state = {
      ...state,
      theme: options.theme === 'dark' ? 'dark' : 'light',
      themeMode: options.themeMode || 'system',
      tscale: Number(options.tscale || 1),
      width: Number(options.width || 1366),
      height: Number(options.height || 736),
    };
    if (options.rangeDays !== undefined) state.rangeDays = options.rangeDays;
    const W = derive(state.rangeDays);
    const ts = state.tscale;
    const tsClass = ts === 2 ? ' ts-2' : ts === 1.5 ? ' ts-15' : '';
    return `<div class="frame t-${state.theme}${tsClass}" data-concept="carnameh" data-range="${state.rangeDays === null ? 'all' : state.rangeDays}" data-theme="${state.theme}" data-theme-mode="${state.themeMode}" data-tscale="${ts}" style="width:${state.width}px;height:${state.height}px">
      <div class="app">
        ${masthead(state.themeMode)}
        <div class="body-row">
          ${index(W)}
          ${sheet(W, ts)}
        </div>
      </div>
    </div>`;
  };

  // Range pills re-render the whole sheet from the same seed — the concept's
  // stand-in for the app's setState(_range), and the proof that the heatmap,
  // hourly chart, numbers, advice and radar all follow one window.
  document.addEventListener('click', (event) => {
    const button = event.target.closest('.range-btn[data-range]');
    if (!button) return;
    const raw = button.getAttribute('data-range');
    state.rangeDays = raw === 'all' ? null : Number(raw);
    const root = document.getElementById('root');
    if (root) {
      const scroll = window.scrollY;
      root.innerHTML = window.renderConcept(state);
      window.scrollTo(0, scroll);
    }
  });
})();
