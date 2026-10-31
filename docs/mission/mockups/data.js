// The single fixed dataset every mockup screen and every direction reads.
// Synthetic values only - nothing here comes from the real user's database.
//
// One timeline, ۱۴۰۵/۰۲/۱۴ .. ۱۴۰۵/۰۸/۰۸ (180 days, oldest first). Every number
// a screen prints is derived from this array at load time; nothing is random at
// render time and no screen re-derives a statistic its own way. The audit
// document (AUDIT.md) lists source, window, unit and formula per number.
//
// The last seven days are pinned session rows so the week chart, the history
// table, the heatmap and the review queue all agree with each other:
//   ۳۰ + ۶۵ + ۲۴ + ۸۸ + ۵۱ + ۲۲ + ۳۸ = ۳۱۸ دقیقه
//
// Everything lives inside an IIFE so this classic script publishes only the two
// window globals below and never collides with the screen renderers.
(function () {
  'use strict';

  const FA_DIGITS = ['۰', '۱', '۲', '۳', '۴', '۵', '۶', '۷', '۸', '۹'];
  const pad = (value) => String(value).padStart(2, '0');

  function fa(value) {
    return String(value).replace(/[0-9]/g, (digit) => FA_DIGITS[Number(digit)]);
  }

  // Persian decimal separator (U+066B), not the Latin full stop: a Latin dot
  // inside a Persian number is what makes ۳.۴ read as a sentence break.
  function faDecimal(value, digits = 1) {
    return fa(Number(value).toFixed(digits)).replace('.', '٫');
  }

  function clockParts(totalSeconds) {
    const seconds = Math.max(0, Math.round(totalSeconds));
    return {
      h: Math.floor(seconds / 3600),
      m: Math.floor((seconds % 3600) / 60),
      s: seconds % 60,
    };
  }

  // Hours + minutes, the way the app prints a lesson total ("۴۹س ۳د").
  function faHM(totalSeconds) {
    const { h, m } = clockParts(totalSeconds);
    if (h === 0) return `${fa(m)}د`;
    return m === 0 ? `${fa(h)}س` : `${fa(h)}س ${fa(m)}د`;
  }

  function faLong(totalSeconds) {
    const { h, m } = clockParts(totalSeconds);
    if (h === 0) return `${fa(m)} دقیقه`;
    return m === 0 ? `${fa(h)} ساعت` : `${fa(h)} ساعت و ${fa(m)} دقیقه`;
  }

  function faMinutes(minutes) {
    return `${fa(minutes)} دقیقه`;
  }

  function faClockHMS(totalSeconds) {
    const { h, m, s } = clockParts(totalSeconds);
    return [h, m, s].map((n) => fa(pad(n))).join(':');
  }

  function faClockMS(totalSeconds) {
    const { m, s } = clockParts(totalSeconds);
    return [m, s].map((n) => fa(pad(n))).join(':');
  }

  // "۳ از ۴", never "۳ / ۴": a slash between two Persian numbers is bidi
  // neutral and the pair renders reversed in an RTL paragraph.
  function faRatio(part, whole) {
    return `${fa(part)} از ${fa(whole)}`;
  }

  function faPercent(part, whole) {
    return whole > 0 ? fa(Math.round((part / whole) * 100)) : fa(0);
  }

  function timeText(hours, minutes) {
    return `${fa(pad(hours))}:${fa(pad(minutes))}`;
  }

  const WEEKDAYS = ['شنبه', 'یک‌شنبه', 'دوشنبه', 'سه‌شنبه', 'چهارشنبه', 'پنجشنبه', 'جمعه'];
  const MONTH_NAMES = ['فروردین', 'اردیبهشت', 'خرداد', 'تیر', 'مرداد', 'شهریور', 'مهر', 'آبان', 'آذر', 'دی', 'بهمن', 'اسفند'];

  /* ---------------- the timeline ---------------- */

  // ۱۴۰۵/۰۲/۱۴ is a Monday and ۱۴۰۵/۰۸/۰۸ is a Friday. Only months 02..08
  // appear, and Jalali months 1..6 have 31 days while 7..11 have 30, so the
  // leap-year rule never has to be guessed here.
  const START = { m: 2, d: 14 };
  const DAY_COUNT = 180;
  const START_WEEKDAY = 2; // 0 = شنبه

  function monthLength(month) {
    return month <= 6 ? 31 : 30;
  }

  function isoDate(month, day) {
    return `۱۴۰۵/${fa(pad(month))}/${fa(pad(day))}`;
  }

  const CALENDAR = [];
  {
    let month = START.m;
    let day = START.d;
    for (let i = 0; i < DAY_COUNT; i += 1) {
      CALENDAR.push({ month, day });
      day += 1;
      if (day > monthLength(month)) {
        day = 1;
        month += 1;
      }
    }
  }

  // The seven pinned days: real session rows, not day totals.
  const PINNED_SESSIONS = [
    { m: 8, d: 2, fromH: 8, fromM: 30, toH: 9, toM: 0, lesson: 'ریاضی', kind: 'study', round: null, quality: null },
    { m: 8, d: 3, fromH: 19, fromM: 15, toH: 20, toM: 20, lesson: 'زیست', kind: 'study', round: null, quality: null },
    { m: 8, d: 4, fromH: 11, fromM: 2, toH: 11, toM: 26, lesson: 'ریاضی', kind: 'review', round: 1, quality: 1 },
    { m: 8, d: 5, fromH: 16, fromM: 40, toH: 18, toM: 8, lesson: 'زیست', kind: 'review', round: 4, quality: 3 },
    { m: 8, d: 6, fromH: 9, fromM: 12, toH: 10, toM: 3, lesson: 'فیزیک', kind: 'review', round: 3, quality: 1 },
    { m: 8, d: 7, fromH: 21, fromM: 10, toH: 21, toM: 32, lesson: 'فیزیک', kind: 'study', round: null, quality: null },
    { m: 8, d: 8, fromH: 9, fromM: 5, toH: 9, toM: 20, lesson: 'فیزیک', kind: 'review', round: 4, quality: 2 },
    { m: 8, d: 8, fromH: 10, fromM: 10, toH: 10, toM: 33, lesson: 'فیزیک', kind: 'study', round: null, quality: null },
  ].map((session) => ({
    ...session,
    minutes: session.toH * 60 + session.toM - (session.fromH * 60 + session.fromM),
    fromText: timeText(session.fromH, session.fromM),
    toText: timeText(session.toH, session.toM),
  }));

  const PINNED_PARTS = new Map();
  for (const session of PINNED_SESSIONS) {
    const key = `${session.m}-${session.d}`;
    if (!PINNED_PARTS.has(key)) PINNED_PARTS.set(key, []);
    PINNED_PARTS.get(key).push({
      lesson: session.lesson,
      minutes: session.minutes,
      fromH: session.fromH,
    });
  }

  const LESSON_DEFS = [
    { id: 0, name: 'ریاضی', weight: 22 },
    { id: 1, name: 'زیست', weight: 28 },
    { id: 2, name: 'شیمی', weight: 32 },
    { id: 3, name: 'فیزیک', weight: 18 },
  ];

  // Deterministic Lehmer generator: the same 180 days on every load, with no
  // Math.random() anywhere, so a screenshot can always be reproduced.
  let seed = 20261031;
  function rand() {
    seed = (seed * 48271) % 2147483647;
    return seed / 2147483647;
  }

  function pickLesson(exclude) {
    const pool = LESSON_DEFS.filter((lesson) => lesson.name !== exclude);
    const total = pool.reduce((sum, lesson) => sum + lesson.weight, 0);
    let roll = rand() * total;
    for (const lesson of pool) {
      roll -= lesson.weight;
      if (roll <= 0) return lesson.name;
    }
    return pool[pool.length - 1].name;
  }

  // Persian study days: Thursday light, Friday heavy, Monday weakest. The
  // factor only shapes the generated days; the pinned week overrides them.
  const WEEKDAY_FACTOR = [1.0, 1.15, 0.8, 1.0, 1.1, 0.65, 1.25];
  const HOUR_POOL = [8, 8, 9, 9, 9, 10, 10, 11, 11, 14, 14, 16, 16, 17, 17, 19, 19, 20, 20, 21, 21, 22];

  const DAYS = CALENDAR.map((date, index) => {
    const weekday = (START_WEEKDAY + index) % 7;
    const iso = isoDate(date.month, date.day);
    const key = `${date.month}-${date.day}`;
    let parts;

    if (index >= DAY_COUNT - 7) {
      parts = PINNED_PARTS.get(key) || [];
    } else {
      const rest = rand() < 0.16;
      const total = rest ? 0 : Math.round((30 + rand() * 55) * WEEKDAY_FACTOR[weekday]);
      if (total <= 0) {
        parts = [];
      } else {
        const first = pickLesson();
        if (rand() < 0.22) {
          const second = pickLesson(first);
          const firstShare = 0.55 + rand() * 0.2;
          const firstMinutes = Math.round(total * firstShare);
          parts = [
            { lesson: first, minutes: firstMinutes, fromH: HOUR_POOL[Math.floor(rand() * HOUR_POOL.length)] },
            { lesson: second, minutes: total - firstMinutes, fromH: HOUR_POOL[Math.floor(rand() * HOUR_POOL.length)] },
          ];
        } else {
          parts = [{ lesson: first, minutes: total, fromH: HOUR_POOL[Math.floor(rand() * HOUR_POOL.length)] }];
        }
      }
    }

    return {
      iso,
      month: date.month,
      day: date.day,
      weekday,
      weekdayName: WEEKDAYS[weekday],
      minutes: parts.reduce((sum, part) => sum + part.minutes, 0),
      parts,
    };
  });

  const TODAY = DAYS[DAYS.length - 1];
  const WEEK_DAYS = DAYS.slice(-7);
  const WEEK_MINUTES = WEEK_DAYS.reduce((sum, day) => sum + day.minutes, 0); // 318
  const TODAY_MINUTES = TODAY.minutes; // 38
  const TOTAL_MINUTES = DAYS.reduce((sum, day) => sum + day.minutes, 0);
  const TOTAL_SECONDS = TOTAL_MINUTES * 60;
  const TOTAL_REVIEWS = DAYS.reduce((sum, day) => sum + day.parts.length, 0);

  /* ---------------- the selected statistics range ---------------- */

  // StatsRange.quarter (lib/models/range_stats.dart:11) - 90 days. The heatmap
  // keeps its own 12-week window, exactly as the app does (weeks x 7 days).
  const RANGE_DAYS = 90;
  const RANGE = DAYS.slice(-RANGE_DAYS);
  const RANGE_SECONDS = RANGE.reduce((sum, day) => sum + day.minutes, 0) * 60;
  const RANGE_REVIEWS = RANGE.reduce((sum, day) => sum + day.parts.length, 0);
  const RANGE_ACTIVE_DAYS = RANGE.filter((day) => day.minutes > 0).length;

  // Peak hour = the hour with the most session *starts* (RangeStats._peakHour,
  // lib/models/range_stats.dart:479), not the hour with the most minutes.
  const PEAK_HOUR = (() => {
    const starts = new Map();
    for (const day of RANGE) {
      for (const part of day.parts) starts.set(part.fromH, (starts.get(part.fromH) || 0) + 1);
    }
    let bestHour = null;
    let bestCount = -1;
    for (const [hour, count] of [...starts.entries()].sort((a, b) => a[0] - b[0])) {
      if (count > bestCount) {
        bestHour = hour;
        bestCount = count;
      }
    }
    return bestHour;
  })();

  const RANGE_LESSONS = LESSON_DEFS.map((definition) => {
    let minutes = 0;
    let reviews = 0;
    let last = null;
    for (const day of RANGE) {
      for (const part of day.parts) {
        if (part.lesson !== definition.name) continue;
        minutes += part.minutes;
        reviews += 1;
        last = day.iso;
      }
    }
    const pinnedLast = [...PINNED_SESSIONS].reverse().find((session) => session.lesson === definition.name);
    return {
      id: definition.id,
      name: definition.name,
      seconds: minutes * 60,
      minutes,
      reviews,
      last: pinnedLast ? isoDate(pinnedLast.m, pinnedLast.d) : last,
      share: RANGE_SECONDS > 0 ? (minutes * 60) / RANGE_SECONDS : 0,
    };
  }).sort((a, b) => b.seconds - a.seconds);

  /* ---------------- lifetime per lesson (the sidebar) ---------------- */

  const LESSONS = LESSON_DEFS.map((definition) => {
    let minutes = 0;
    let reviews = 0;
    for (const day of DAYS) {
      for (const part of day.parts) {
        if (part.lesson !== definition.name) continue;
        minutes += part.minutes;
        reviews += 1;
      }
    }
    return { id: definition.id, name: definition.name, seconds: minutes * 60, reviews, minutes };
  });

  /* ---------------- the 12-week activity calendar ---------------- */

  // 84 days = exactly 12 Saturday-to-Friday weeks, oldest week first.
  const HEAT_WINDOW = DAYS.slice(-84);
  const HEAT_BUSIEST = Math.max(...HEAT_WINDOW.map((day) => day.minutes));
  const HEAT_TOTAL_MINUTES = HEAT_WINDOW.reduce((sum, day) => sum + day.minutes, 0);
  const HEAT_ACTIVE_DAYS = HEAT_WINDOW.filter((day) => day.minutes > 0).length;

  // Same cut points as the app (lib/widgets/activity_heatmap.dart:280):
  // share of the busiest day *inside the visible window*, not of all history.
  function heatLevel(minutes) {
    if (minutes <= 0) return 0;
    const share = minutes / HEAT_BUSIEST;
    if (share <= 0.1) return 1;
    if (share <= 0.3) return 2;
    if (share <= 0.58) return 3;
    return 4;
  }

  const HEATMAP = [];
  for (let week = 0; week < 12; week += 1) {
    const row = HEAT_WINDOW.slice(week * 7, week * 7 + 7).map((day) => ({
      ...day,
      level: heatLevel(day.minutes),
      isToday: day === TODAY,
    }));
    HEATMAP.push(row);
  }

  const HEAT_STATS = {
    activeDays: HEAT_ACTIVE_DAYS,
    totalDays: HEAT_WINDOW.length,
    busiestMinutes: HEAT_BUSIEST,
    busiestDate: HEAT_WINDOW.find((day) => day.minutes === HEAT_BUSIEST).iso,
    averageActiveMinutes: HEAT_ACTIVE_DAYS > 0 ? Math.round(HEAT_TOTAL_MINUTES / HEAT_ACTIVE_DAYS) : 0,
    averageWeekMinutes: Math.round(HEAT_TOTAL_MINUTES / 12),
    totalMinutes: HEAT_TOTAL_MINUTES,
    start: HEAT_WINDOW[0].iso,
    end: HEAT_WINDOW[HEAT_WINDOW.length - 1].iso,
  };

  /* ---------------- range-scoped feeds (Statistics concept) ---------------- */

  // The full 180-day timeline as heatmap rows, so the concept can scope the
  // calendar to any window (Q6: the heatmap follows the selected range).
  // Levels are NOT precomputed here on purpose: the app's cut points are a
  // share of the busiest day *inside the visible window*, so the renderer
  // must re-derive them per window (MOCK_FMT.heatLevel).
  const HEATMAP_FULL = DAYS.map((day) => ({
    ...day,
    isToday: day === TODAY,
  }));

  // Month bars: the current Jalali month-to-date and the same number of
  // elapsed days of the previous month, matching the elapsed-previous-period
  // comparison the app's month chart prints (PeriodComparison).
  const MONTH_ELAPSED = DAYS.filter((day) => day.month === TODAY.month);
  const MONTH_PREVIOUS = DAYS.filter(
    (day) => day.month === TODAY.month - 1 && day.day <= MONTH_ELAPSED.length,
  );
  const MONTH_CURRENT_MINUTES = MONTH_ELAPSED.reduce((sum, day) => sum + day.minutes, 0);
  const MONTH_PREVIOUS_MINUTES = MONTH_PREVIOUS.reduce((sum, day) => sum + day.minutes, 0);

  // Week comparison: this trailing week vs the one before it, the same pair
  // the app's week chart compares.
  const PREV_WEEK_MINUTES = DAYS.slice(-14, -7).reduce((sum, day) => sum + day.minutes, 0);

  /* ---------------- week, today, hourly ---------------- */

  const WEEK = WEEK_DAYS.map((day) => ({
    day: day.weekdayName,
    iso: day.iso,
    minutes: day.minutes,
    today: day === TODAY,
  }));

  const HOURLY_TODAY = Array.from({ length: 24 }, (_, hour) =>
    PINNED_SESSIONS.filter((session) => session.m === 8 && session.d === 8 && session.fromH === hour).reduce(
      (sum, session) => sum + session.minutes,
      0,
    ),
  );

  const GOAL_MINUTES = 60; // DailyGoalService.defaultMinutes (1..480 range)
  const TODAY_GOAL_PERCENT = Math.round((TODAY_MINUTES / GOAL_MINUTES) * 100);
  const WEEK_DAY_AVERAGE = Math.round(WEEK_MINUTES / 7);
  const WEEK_GOAL_PERCENT = Math.round((WEEK_DAY_AVERAGE / GOAL_MINUTES) * 100);

  /* ---------------- review queue and history ---------------- */

  // Due dates are lastCompleted + scheduler interval. The rows are ordered the
  // way the app orders its queue: oldest debt first (review_schedule_service
  // sort by dueAt), risk only breaking ties inside a due class.
  const DUE_QUEUE = [
    {
      lesson: 'شیمی',
      last: '۱۴۰۵/۰۸/۰۱',
      due: '۱۴۰۵/۰۸/۰۶',
      overdueDays: 2,
      round: 6,
    },
    {
      lesson: 'ریاضی',
      last: '۱۴۰۵/۰۸/۰۴',
      due: '۱۴۰۵/۰۸/۰۷',
      overdueDays: 1,
      round: 1,
      active: true,
    },
    {
      lesson: 'زیست',
      last: '۱۴۰۵/۰۸/۰۵',
      due: '۱۴۰۵/۰۸/۰۸',
      overdueDays: 0,
      round: 4,
    },
  ];

  const QUALITY_LABELS = {
    0: 'فراموش کردم',
    1: 'معمولی',
    2: 'راحت بودم',
    3: 'سخت بود',
    3: 'سخت بود',
  };

  const HISTORY = [...PINNED_SESSIONS]
    .sort((a, b) => b.m - a.m || b.d - a.d || b.fromH - a.fromH || b.fromM - a.fromM)
    .map((session) => ({
      iso: isoDate(session.m, session.d),
      weekday: WEEKDAYS[(START_WEEKDAY + (CALENDAR.findIndex((date) => date.m === session.m && date.d === session.d))) % 7],
      from: session.fromText,
      to: session.toText,
      lesson: session.lesson,
      minutes: session.minutes,
      kind: session.kind,
      round: session.round,
      quality: session.quality,
      qualityLabel: session.quality === null ? null : QUALITY_LABELS[session.quality],
    }));

  const HISTORY_MINUTES = HISTORY.reduce((sum, row) => sum + row.minutes, 0);

  // The running session is not in the timeline yet: it is saved on "پایان و ثبت".
  const ACTIVE_SESSION = {
    lesson: 'ریاضی',
    startText: '۱۴:۰۵',
    elapsedSeconds: 23 * 60 + 45,
    goalMinutes: 30,
  };

  const LAST_BACKUP = {
    date: '۱۴۰۵/۰۸/۰۷',
    time: '۲۲:۱۰',
    lessons: LESSON_DEFS.length,
    reviews: TOTAL_REVIEWS,
  };

  /* ---------------- the weekly report copy ---------------- */

  const WEEK_BY_LESSON = LESSON_DEFS.map((definition) => ({
    name: definition.name,
    minutes: WEEK_DAYS.reduce(
      (sum, day) => sum + day.parts.filter((part) => part.lesson === definition.name).reduce((s, part) => s + part.minutes, 0),
      0,
    ),
  })).sort((a, b) => b.minutes - a.minutes);

  const WEEKLY_REPORT = [
    `تمرکز زمانی — جمع هفته ${faMinutes(WEEK_MINUTES)} · میانگین روز ${faMinutes(WEEK_DAY_AVERAGE)} · هدف روزانه ${faMinutes(GOAL_MINUTES)}`,
    `ساعت اوج — ${timeText(PEAK_HOUR, 0)} · بر پایهٔ شروع ${fa(RANGE_REVIEWS)} جلسه در ${fa(RANGE_DAYS)} روز اخیر`,
    `پوشش درس‌ها — این هفته: ${WEEK_BY_LESSON.map((lesson) => `${lesson.name} ${fa(lesson.minutes)}`).join(' · ')} دقیقه`,
  ];

  /* ---------------- invariants ---------------- */

  // A mockup that prints numbers it did not compute is the bug this file
  // exists to prevent, so the sums are checked here instead of trusted.
  function check(condition, message) {
    if (!condition) throw new Error(`mockup data: ${message}`);
  }
  check(DAYS.length === DAY_COUNT, 'timeline length');
  check(DAYS[DAY_COUNT - 1].iso === '۱۴۰۵/۰۸/۰۸', 'timeline must end on ۱۴۰۵/۰۸/۰۸');
  check(WEEK_MINUTES === 318, `week total must be 318, got ${WEEK_MINUTES}`);
  check(TODAY_MINUTES === 38, `today must be 38, got ${TODAY_MINUTES}`);
  check(HISTORY_MINUTES === WEEK_MINUTES, 'history rows must add up to the week');
  check(HEAT_WINDOW.length === 84 && HEATMAP.length === 12, 'heatmap window must be 12 weeks');
  check(HEAT_WINDOW[0].weekday === 0, 'heatmap must start on Saturday');
  check(TOTAL_MINUTES === DAYS.reduce((sum, day) => sum + day.minutes, 0), 'lesson totals must equal the timeline');
  check(
    LESSONS.reduce((sum, lesson) => sum + lesson.seconds, 0) === TOTAL_SECONDS,
    'per-lesson seconds must add up to the total',
  );
  check(
    LESSONS.reduce((sum, lesson) => sum + lesson.reviews, 0) === TOTAL_REVIEWS,
    'per-lesson reviews must add up to the total',
  );

  window.MOCK_DATA = {
    LESSONS,
    TOTAL_SECONDS,
    TOTAL_REVIEWS,
    WEEK,
    WEEK_MINUTES,
    TODAY_MINUTES,
    GOAL_MINUTES,
    TODAY_GOAL_PERCENT,
    WEEK_DAY_AVERAGE,
    WEEK_GOAL_PERCENT,
    HOURLY_TODAY,
    HEATMAP,
    HEATMAP_FULL,
    HEAT_STATS,
    MONTH_BARS: {
      elapsedDays: MONTH_ELAPSED.length,
      current: MONTH_ELAPSED.map((day) => ({ day: day.day, iso: day.iso, minutes: day.minutes, today: day === TODAY })),
      previousElapsed: MONTH_PREVIOUS.map((day) => ({ day: day.day, iso: day.iso, minutes: day.minutes })),
      currentMinutes: MONTH_CURRENT_MINUTES,
      previousMinutes: MONTH_PREVIOUS_MINUTES,
      currentMonth: MONTH_ELAPSED[0].month,
      previousMonth: TODAY.month - 1,
    },
    PREV_WEEK_MINUTES,
    DUE_QUEUE,
    HISTORY,
    HISTORY_MINUTES,
    WEEKLY_REPORT,
    RANGE: {
      days: RANGE_DAYS,
      seconds: RANGE_SECONDS,
      reviews: RANGE_REVIEWS,
      activeDays: RANGE_ACTIVE_DAYS,
      peakHour: PEAK_HOUR,
      perLesson: RANGE_LESSONS,
    },
    ACTIVE_SESSION,
    QUALITY_LABELS,
    LAST_BACKUP,
    DAYS,
  };

  window.MOCK_FMT = {
    fa,
    faDecimal,
    faHM,
    faLong,
    faMinutes,
    faClockHMS,
    faClockMS,
    faRatio,
    faPercent,
    timeText,
    WEEKDAYS,
    MONTH_NAMES,
    // The app's own heatmap cut points (activity_heatmap.dart:280): a share
    // of the busiest day inside the visible window, re-derived per window.
    heatLevel(minutes, busiest) {
      if (minutes <= 0) return 0;
      const share = minutes / Math.max(busiest, 1);
      if (share <= 0.1) return 1;
      if (share <= 0.3) return 2;
      if (share <= 0.58) return 3;
      return 4;
    },
  };
})();
