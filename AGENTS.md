# AGENTS.md — Study Review Tracker

## این پروژه چیست و با چه فناوری ساخته شده

اپلیکیشن **دسکتاپ** (نه وب) برای ثبت و مرور جلسات مطالعه. رابط کاربری **فارسی و RTL** است،
داده‌ها به‌صورت محلی در **SQLite** نگهداری می‌شوند و **Firebase** فقط برای همگام‌سازی
اختیاری به کار می‌رود.

**فناوری: Flutter دسکتاپ (Windows-first)، رندرشده به‌صورت نیتیو — نه پوستهٔ وب.**

- `windows/runner/main.cpp` یک میزبان Win32 است که موتور Flutter را جاسازی می‌کند
  (`FlutterWindow`، `flutter_windows.dll`). این یک رندرکنندهٔ نیتیو است، نه WebView.
- **نه Electron، نه Tauri، نه Neutralino.** بنابراین **playwright برای این پروژه به کار نمی‌آید** و
  نباید برای تست آن به کار رود. ابزار درست برای بازرسی رابط کاربری، `cua-driver` است (بخش تست بصری).
- پلتفرم‌های دیگر (`linux/`, `macos/`, `android/`) در ریشه هستند ولی هدف اصلی Windows است.
- نسخه: `pubspec.yaml` → `1.5.31+51`، constraint ‏`sdk: ">=3.3.0 <4.0.0"`، Flutter stable.

## دستورهای واقعی build / run / test

```bash
flutter pub get
dart format --output=none .        # CI این را gate می‌کند
flutter analyze --no-fatal-infos  # دقیقاً همان چیزی که CI اجرا می‌کند
flutter test                       # ۳۶ فایل تست، ۳۰۶ تست
flutter test --coverage
```

برای تست یک فایل یا یک تست خاص (سریع‌ترین رفت‌وبرگشت در این پروژه):

```bash
flutter test test/stats_dashboard_test.dart
flutter test test/stats_dashboard_test.dart --plain-name "the numbers band is the window total and nothing else"
```

### build روی این ماشین **کار نمی‌کند** — نباید تلاش شود

این دستگاه **Visual Studio C++ workload ندارد**، پس هم `flutter build windows --release` و هم
`flutter run -d windows` با خطای زیر شکست می‌خورند:

```
Unable to find suitable Visual Studio toolchain. Please run `flutter doctor` for more details.
flutter doctor  →  [X] Visual Studio - develop Windows apps
```

**راه واقعی build و اجرا: GitHub Actions.**

```bash
git push origin main
gh workflow run build-windows.yml --ref main -f build_android=false
gh run list --limit 3
```

workflow هر build موفق را در یک release جدا با تگ `v<version>-<short-sha>` منتشر می‌کند و
`StudyReviewTracker-Windows-x64.zip` می‌سازد. آخرین build موفق: run `36989307283`
(commit `36f2050`، تگ `v1.5.31-51-36f2050`).

- `ci.yml` روی هر push به `main` اجرا می‌شود (format + analyze + test + coverage) و یک
  assertion جدا برای permissionهای Android دارد.
- `build-windows.yml` فقط با تگ نسخه یا dispatch دستی اجرا می‌شود.

## نسخهٔ نصب‌شده و محل دادهٔ واقعی

- نصب فعال روی این ماشین: `D:\software\Study\StudyReviewTracker.exe`
  (بستهٔ release شامل `flutter_windows.dll`، پلاگین‌ها و پوشهٔ `data/`).
- دیتابیس زندهٔ کاربر:
  `C:\Users\Administrator\AppData\Roaming\Study Review Tracker\Study Review Tracker\study_tracker.db`
  (نام فایل و نسخهٔ schema از `AppConfig`: `study_tracker.db`, `dbVersion = 9`؛ مسیر از
  `getAppDatabasePath` می‌آید، نه از کنار exe).
- عنوان پنجره از Dart ست می‌شود (`main.dart:136` → «ردیاب مرور مطالعه») و بر عنوان
  `L"Study Review Tracker"` در `main.cpp` غلبه می‌کند. هنگام جست‌وجوی پنجره با دنبالهٔ فارسی
  بگردید، نه انگلیسی.

## قراردادهایی که از کد موجود استخراج شده

1. **آنalyzer کل کد را type-check نمی‌کند.** به همین دلیل `test/entry_points_compile_test.dart`
   وجود دارد و هر entry point را import می‌کند. **هر فایل widget/service جدیدی که entry point
   است باید به فهرست import همان تست اضافه شود**، وگرنه شکستش تا اولین build واقعی پنهان می‌ماند.
2. **`analysis_options.yaml` سخت‌گیر است**: `strict-casts: true`، و lintهای فعال
   `unawaited_futures`، `prefer_const_constructors`، `prefer_const_constructors_in_immutables`،
   `require_trailing_commas`. یعنی trailing comma و const اجباری‌اند.
   `analysis_options` مسیرهای `build/`, `windows/`, `macos/`, `linux/`, `android/`, `web/` را
   exclude کرده — کد نیتیو آنجا **هیچ‌وقت** توسط analyze پوشش داده نمی‌شود.
3. **Semantics بخشی از رابط کاربری است، نه تزئین.** کل کنترل‌های قابل کلیک `Semantics` دارند و
   از درخت accessibility قابل هدف‌گیری‌اند (بخش بعد). هنگام افزودن کنترل جدید، برچسب فارسی و
   معنادار بدهید؛ تست‌های داشبورد به متن‌های قابل مشاهده وابسته‌اند.
4. **ارقام فارسی**: همهٔ اعداد نمایشی از `core/formatting/fa_format.dart` می‌آیند. تست‌ها بررسی
   می‌کنند که ارقام لاتین نشت نکنند. تقویم و ماه‌ها **جلالی** (`core/formatting/jalali.dart`).
5. **آمار همیشه همهٔ جلسات فعال را حساب می‌کند**، صرف‌نظر از `counts_as_review`. آن ستون فقط تعیین
   می‌کند جلسه وارد صف مرور بشود یا نه (کارت‌ها، heatmap و نمودار روند از آن مستقل‌اند).
6. **کوئری‌های آمار از پیش‌شرط مشترک `ReviewRepository._activeSessions` استفاده می‌کنند** که هم
   `review_sessions.deleted_at` و هم `lessons.deleted_at` را چک می‌کند. هر کوئری جدید آماری باید
   از همان استفاده کند، وگرنه حذف درس دوباره از کارت‌ها/heatmap جدا می‌افتد و تاریخچه را ترک می‌کند.
7. **مرزبندی روز بر مبنای تقویم محلی** است، نه UTC (اختلاف ۳:۳۰+ ایران روزها را جابه‌جا می‌کند).
   هفته از **شنبه** شروع می‌شود (`startOfIranianWeek`).
8. **هر تغییر schema نیاز به migration و bump کردن `AppConfig.dbVersion` دارد.**
9. تایمر: دیتابیس **wall-clock** را ذخیره می‌کند (نه Stopwatch). این یک تصمیم محصول باز است.
10. پنجرهٔ overlay تایمر (`lib/windows/review_overlay.dart`) یک **پنجرهٔ جدا و frameless** است که
    فقط در جریان مرور فعال ظاهر می‌شود؛ در حالت عادی اپ یک پنجره دارد.
11. `core.autocrlf=true` است و فایل‌ها **mixed** هستند (بعضی CRLF، بعضی LF).
    **line ending هر فایل را همان‌طور که هست حفظ کنید.** هر commit پیام موضوعی به زبان انگلیسی
    داشته باشد که *چرا* را توضیح دهد، نه فقط *چه* را.

## تست بصری UI چطور انجام می‌شود

دو مسیر جدا وجود دارد. هیچ golden/screenshot test در پروژه **وجود ندارد**
(هیچ `matchesGoldenFile` در ۳۶ فایل تست نیست)؛ اگر خواستید golden اضافه کنید، اول بپرسید.

### الف) تست widget (سریع، بدون اجرای برنامه)

الگوی غالب در `test/stats_dashboard_test.dart`: `testWidgets` + `pumpWidget` با
`StatisticsTab`/`HomeScreen` و داده‌های ثابت، سپس بررسی نبود خطای overflow در سطح‌های منطقی
معیین (۱۰۸۰×۲۲۵۰، ۱۲۸۰×۸۰۰، ۱۳۶۶×۷۲۰ و scaling ۱۲۵٪/۱۵۰٪). این مسیر واقعاً layout را
می‌سنجد و باید قبل از هر تغییر ظاهری اجرا شود.

### ب) بازرسی اپ واقعی با cua-driver (اختیاری، برای تأیید چشمی)

```text
list_windows              → StudyReviewTracker.exe  pid=10692  window_id=2098330
                            عنوان: «ردیاب مرور مطالعه»
get_window_state(pid, window_id) → اسکرین‌شات + درخت UIA
```

**درخت accessibility غنی است، ولی نه برای نمودارها.** این را صریح نگه دارید:

- **۲۳ عنصر ایندکس‌شده** برگشت داده می‌شود. هر Button، فیلتر بازه، دکمهٔ ناوبری و نوار پایین
  `actions=[invoke]` دارد و **با `element_token` قابل کلیک است**.
- کل محتوای صفحه زیر **یک Group بزرگ** است؛ عمق درخت کم است و ترتیب عناصر همیشه با ترتیب
  بصری یکی نیست.
- **داخل چارت‌ها هیچ عنصری وجود ندارد.** هیت‌مپ، نمودار ساعتی و نمودار پیش‌بینی هرکدام فقط یک
  `Group` با نام دسترس‌پذیریِ به‌هم‌چسبیده هستند و برچسب محورها به شکل یک `Text` واحد برمی‌گردد
  (مثلاً «۰ ۲۵ ۵۰ میانگین ۵ ۰ ۳ ۶ ۹ ۱۲ ۱۵ ۱۸ ۲۱…»). نه میله‌ها نه خانه‌های heatmap
  قابل هدف‌گیری نیستند.
- **نتیجهٔ عملی:** برای hover روی میله، کلیک روی یک خانهٔ هیت‌مپ یا هر تعامل داخل نمودار
  **مختصات پیکسلی لازم است** (`click` با `x`/`y` روی همان capture). `element_token` را فقط
  برای کنترل‌های واقعی به کار ببرید.
- اسکرین‌شات روی سطح فیزیکی گرفته می‌شود و مختصات آن مختصات window است، نه صفحه.
- **hover با ماوس واقعی کار می‌کند و با کلیک تضمین نمی‌شود.** `Tooltip`ها `waitDuration: 250ms` دارند؛
  کلیک روی میله ممکن است اصلاً tooltip نشان ندهد چون ماوس فقط لحظه‌ای آنجاست. ماوس را *حرکت* بدهید.
- پیمایش عمودی با چرخ ماوس روی خود نمودار ساعتی (که `PageView` افقی است) در بعضی مواقع بلعیده
  می‌شود و صفحه اسکرول نمی‌شود؛ روی ناحیهٔ خنثی اسکرول کنید. **تکرارشده نشد** و fix نشده است.

### اگر اپ کرش کرد

پنجرهٔ سیاه با درخت خالی یعنی پروسه مرده، نه اینکه درخت accessibility خراب است. مدرک از Event Log:

```powershell
Get-WinEvent -FilterHashtable @{LogName='Application'; StartTime=(Get-Date).AddMinutes(-30)} |
  Where-Object { $_.Message -match 'StudyReviewTracker' } |
  Select-Object -First 4 TimeCreated, Id, Message
```

یک بار روی نسخهٔ `1.5.31.51` (commit `36f2050`) دیده شد:
`Application Error 1000`، ماژول `flutter_windows.dll`، `exception code 0xc0000005` (ACCESS_VIOLATION)
در offset `0x8fe1c1` و دو ثانیه بعد `0xc000041d` در همان offset. **بازتولید نشد** — بعد از راه‌اندازی مجدد،
۲۵ ثانیه بی‌خکم، چند بار پیمایش درخت accessibility، و همان توالی کلیک + اسکرول روی نمودار، اپ سالم ماند.
پس علت نامعلوم است و کد پروژه نمی‌تواند تأییدش کند؛ اگر دوباره دیدید، قبل از هر چیز همین Event Log را
بگیرید و به منبع اشاره کنید. داده‌های SQLite در چنین کرشی سالم می‌مانند.

## چه چیزی را نباید لمس کرد

- **دادهٔ کاربر.** فایل `study_tracker.db` در `%APPDATA%` متعلق به کاربر واقعی است. هیچ اسکریپت
  reset/پاک‌سازی یا تستی که آن را بازنویسی کند ننویسید؛ برای تست، دیتابیس موقت بسازید
  (الگوی موجود در `app_database_test.dart`).
- **`windows/`, `linux/, macos/, android/`** — از analyzer exclude هستند و toolchain بومی روی این
  ماشین وجود ندارد، پس خطای کامپایل آن‌ها تا CI لو نمی‌رود. با احتیاط دست بزنید.
- **workflow `ci.yml`**: assertion مربوط به `INTERNET` و `MANAGE_EXTERNAL_STORAGE` را حذف یا
  خنثی نکنید؛ همگام‌سازی ابری و auto-import به آن‌ها وابسته‌اند.
- **line endingها** — چون مخلوط‌اند، تبدیل سراسری (مثلاً یکدست‌سازی به LF یا CRLF) ممنوع است.
- **refactorهای پرریسک کارایی** تا وقتی تست «همان خروجیِ قبل» نوشته نشده: full scan، `O(n²)`،
  کوئری صفحه‌بندی‌شده، تایمر monotonic، overlay IPC، debounce جست‌وجو.
- **منوی سه‌نقطه** حذف نشود و **تاریخ نسبی** («۳ روز پیش») اضافه نشود — هر دو تصمیم صریح
  کاربرند.
- **Semantics موجود** را برای «مرتب‌سازی» یا کوتاه‌کردن حذف نکنید؛ درخت accessibility تنها سطح
  تست بصری خودکار این پروژه است.
- خط‌های CRLF/LF و پیام‌های commit موضوعی: طبق بند ۱۱ رفتار کنید.

## نامعلوم

- سرعت واقعی و رفتار همگام‌سازی با سرور واقعی Firebase تست نشده (کلید/credential واقعی در آرشیو نیست).
- عملکرد `linux/`, `macos/` و مسیر Android در این محیط بررسی نشده است.
- صحت امضای دیجیتال بیلدها بررسی نشده؛ `ARTIFACT_SIGNING_ENABLED` روی `false` است و بیلدها
  **unsigned** هستند.
- اینکه آیا رفتار «اولویت دادن صف به عقب‌افتاده‌ها در حالت running» باید تغییر کند یا نه،
  تصمیم حل‌نشدهٔ کاربر است (کد فعلی در `review_tab.dart` همین کار را می‌کند).