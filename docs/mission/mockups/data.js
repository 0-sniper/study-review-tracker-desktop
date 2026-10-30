// The single fixed dataset every mockup screen and every direction reads.
// Synthetic values only - nothing here comes from the real user's database.
// Totals are pinned by the approved plan: 257:52 of study, 709 reviews.

// Everything lives inside an IIFE so this classic script publishes only the two
// window globals below and never collides with the screen renderers.
(function () {

const FA_DIGITS = ['۰', '۱', '۲', '۳', '۴', '۵', '۶', '۷', '۸', '۹'];

function fa(value) {
  return String(value).replace(/[0-9]/g, (d) => FA_DIGITS[Number(d)]);
}

function clockParts(totalSeconds) {
  const s = Math.max(0, Math.round(totalSeconds));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  return { h, m, s: s % 60 };
}

// Hours + minutes, the way the app prints a lesson total ("۴۹س ۳د").
function faHM(totalSeconds) {
  const { h, m } = clockParts(totalSeconds);
  if (h === 0) return `${fa(m)}د`;
  return m === 0 ? `${fa(h)}س` : `${fa(h)}س ${fa(m)}د`;
}

// Long form used by the statistics anchor ("۳۹ ساعت و ۱۲ دقیقه").
function faLong(totalSeconds) {
  const { h, m } = clockParts(totalSeconds);
  if (h === 0) return `${fa(m)} دقیقه`;
  return m === 0 ? `${fa(h)} ساعت` : `${fa(h)} ساعت و ${fa(m)} دقیقه`;
}

function faClockHMS(totalSeconds) {
  const { h, m, s } = clockParts(totalSeconds);
  return [h, m, s].map((n) => fa(String(n).padStart(2, '0'))).join(':');
}

function faClockMS(totalSeconds) {
  const { m, s } = clockParts(totalSeconds);
  return [m, s].map((n) => fa(String(n).padStart(2, '0'))).join(':');
}

const LESSONS = [
  { id: 0, name: 'ریاضی', seconds: 49 * 3600 + 3 * 60, reviews: 139, hue: 0 },
  { id: 1, name: 'زیست', seconds: 72 * 3600 + 28 * 60, reviews: 207, hue: 1 },
  { id: 2, name: 'شیمی', seconds: 90 * 3600 + 43 * 60, reviews: 219, hue: 2 },
  { id: 3, name: 'فیزیک', seconds: 45 * 3600 + 38 * 60, reviews: 144, hue: 3 },
];

const TOTAL_SECONDS = LESSONS.reduce((sum, l) => sum + l.seconds, 0); // 257:52
const TOTAL_REVIEWS = LESSONS.reduce((sum, l) => sum + l.reviews, 0); // 709

// Iranian week, Saturday first. All seven days have elapsed in this sample and
// the sum is the 318 minutes the weekly report quotes.
const WEEK = [
  { day: 'شنبه', minutes: 30, date: '۱۴۰۵/۰۸/۰۲' },
  { day: 'یک‌شنبه', minutes: 65, date: '۱۴۰۵/۰۸/۰۳' },
  { day: 'دوشنبه', minutes: 24, date: '۱۴۰۵/۰۸/۰۴' },
  { day: 'سه‌شنبه', minutes: 88, date: '۱۴۰۵/۰۸/۰۵' },
  { day: 'چهارشنبه', minutes: 51, date: '۱۴۰۵/۰۸/۰۶' },
  { day: 'پنجشنبه', minutes: 22, date: '۱۴۰۵/۰۸/۰۷' },
  { day: 'جمعه', minutes: 38, date: '۱۴۰۵/۰۸/۰۸', today: true },
];

const WEEK_MINUTES = WEEK.reduce((sum, d) => sum + d.minutes, 0); // 318
const DAILY_GOAL_MINUTES = 480;
// averageDailyMinutes / dailyGoalMinutes, the same formula the weekly insight
// uses (318 / 7 = 45.4 -> 9%).
const GOAL_PERCENT = Math.round((WEEK_MINUTES / 7 / DAILY_GOAL_MINUTES) * 100);
const TODAY_MINUTES = WEEK[WEEK.length - 1].minutes;

// 24 hourly buckets for today (sum = 38 minutes).
const HOURLY_TODAY = [
  0, 0, 0, 0, 0, 0, 0, 8, 12, 0, 0, 0, 0, 0, 0, 0, 18, 0, 0, 0, 0, 0, 0, 0,
];

// Last six Jalali months of minutes - the month chart keeps the blue.
const MONTHS = [
  { label: 'خرداد', minutes: 1160 },
  { label: 'تیر', minutes: 1425 },
  { label: 'مرداد', minutes: 1290 },
  { label: 'شهریور', minutes: 1610 },
  { label: 'مهر', minutes: 1748 },
  { label: 'آبان', minutes: 1320 },
];

// Deterministic 12 x 7 heatmap (weeks x days). 0 = untouched, 4 = busiest.
const HEATMAP = (() => {
  const rows = [];
  let seed = 7;
  for (let w = 0; w < 12; w += 1) {
    const week = [];
    for (let d = 0; d < 7; d += 1) {
      seed = (seed * 1103515245 + 12345) % 2147483648;
      const roll = seed / 2147483648;
      const level = roll < 0.28 ? 0 : roll < 0.52 ? 1 : roll < 0.74 ? 2 : roll < 0.9 ? 3 : 4;
      week.push(level);
    }
    rows.push(week);
  }
  // The last cell is today, which always has study behind it.
  rows[rows.length - 1][6] = 3;
  return rows;
})();

const DUE_QUEUE = [
  { lesson: 'زیست', due: '۱۴۰۵/۰۸/۰۸', intervalDays: 7, round: 4, overdueDays: 0 },
  { lesson: 'شیمی', due: '۱۴۰۵/۰۸/۰۶', intervalDays: 14, round: 6, overdueDays: 2 },
  { lesson: 'ریاضی', due: '۱۴۰۵/۰۸/۰۹', intervalDays: 3, round: 2, overdueDays: 0 },
];

const HISTORY = [
  { date: '۱۴۰۵/۰۸/۰۸', from: '۱۴:۰۵', to: '۱۴:۴۳', lesson: 'ریاضی', minutes: 38, quality: 3, round: 'مرور ۲' },
  { date: '۱۴۰۵/۰۸/۰۶', from: '۰۹:۱۲', to: '۱۰:۰۳', lesson: 'شیمی', minutes: 51, quality: 4, round: 'مرور ۶' },
  { date: '۱۴۰۵/۰۸/۰۵', from: '۱۶:۴۰', to: '۱۸:۰۸', lesson: 'زیست', minutes: 88, quality: 3, round: 'مرور ۴' },
  { date: '۱۴۰۵/۰۸/۰۴', from: '۱۱:۰۲', to: '۱۱:۲۶', lesson: 'فیزیک', minutes: 24, quality: 2, round: 'مرور ۱' },
  { date: '۱۴۰۵/۰۸/۰۳', from: '۱۹:۱۵', to: '۲۰:۲۰', lesson: 'شیمی', minutes: 65, quality: 4, round: 'مرور ۵' },
  { date: '۱۴۰۵/۰۸/۰۲', from: '۰۸:۳۰', to: '۰۹:۰۰', lesson: 'ریاضی', minutes: 30, quality: 3, round: 'مرور ۱' },
];

const WEEKLY_REPORT = [
  'تمرکز زمانی — جمع هفته: ۳۱۸ دقیقه · ساعت اوج تمرکز: ۱۴:۰۰ · هدف روزانه: ۴۸۰ دقیقه · رسیدن به ۹٪ آن',
  'دشمن اصلی هفته — زیست: این هفته بیشتر تمرکزت روی «شیمی» بوده؛ به «زیست» کمتر از ۱۰٪ از وقتت رسیده — بد نیست امروز بهش سر بزنی.',
  'الگوی مطالعه — عادتی (۶۸٪): مطالعهٔ تقریباً روزانه حدود ۸۵ دقیقه. سهم روزهای عضو خوشهٔ غالب از پنجرهٔ ۹۰ روزه.',
  'قضاوت — روی ۱۶ مرور اخیر که فیت آن‌ها را ندیده است (شامل ۱ فراموشی).',
];

const INTERVALS = [1, 3, 7, 14];
const LAST_BACKUP = { date: '۱۴۰۵/۰۸/۰۷', time: '۲۲:۱۰', lessons: 4, reviews: 709 };

window.MOCK_DATA = {
  LESSONS, TOTAL_SECONDS, TOTAL_REVIEWS, WEEK, WEEK_MINUTES, DAILY_GOAL_MINUTES,
  GOAL_PERCENT, TODAY_MINUTES, HOURLY_TODAY, MONTHS, HEATMAP, DUE_QUEUE, HISTORY,
  WEEKLY_REPORT, INTERVALS, LAST_BACKUP,
};
window.MOCK_FMT = { fa, faHM, faLong, faClockHMS, faClockMS };

})();
