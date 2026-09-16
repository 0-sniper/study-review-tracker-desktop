# راهنمای تحلیل برای Claude

## پروژه
این پروژه یک برنامهٔ دسکتاپ Flutter برای ثبت و مرور جلسات مطالعه است. رابط کاربری فارسی و RTL است و داده‌ها به‌صورت محلی در SQLite نگهداری می‌شوند؛ Firebase برای همگام‌سازی اختیاری استفاده می‌شود.

## نقاط اصلی برای بررسی

- `lib/main.dart`: نقطهٔ ورود برنامه و تنظیمات MaterialApp، locale و theme.
- `lib/screens/home_screen.dart`: ساختار صفحهٔ اصلی، سایدبار، نوار بالایی و جابه‌جایی تب‌ها.
- `lib/widgets/review_tab.dart`: صفحهٔ مرور، تایمر، صف مرور و تنظیمات فاصلهٔ مرور.
- `lib/windows/review_overlay.dart`: پنجرهٔ شیشه‌ای تایمر روی دسکتاپ و فرمان‌های pause/resume/stop.
- `lib/widgets/lesson_sidebar.dart`: فهرست درس‌ها و عملیات مربوط به آن‌ها.
- `lib/widgets/desktop_glass_navigation_pill.dart`: نوار ناوبری دسکتاپ.
- `lib/view_models/active_review_view_model.dart`: وضعیت تایمر و ثبت جلسه.
- `lib/view_models/app_view_model.dart`: وضعیت مرکزی درس‌ها، جلسات و refresh.
- `lib/data/app_database.dart`: schema و migrationهای SQLite.
- `lib/data/review_repository.dart`: create/update/delete و queryهای جلسات و آمار.
- `lib/models/review_session.dart`: مدل جلسه و تبدیل map دیتابیس.
- `lib/services/firestore_sync_service.dart`: payload، تشخیص تعارض، اعمال داده‌های Firebase و بازگردانی پشتیبان.
- `lib/utils/time_utils.dart`: تبدیل UTC/local، تقویم محلی، مدت و قالب‌بندی زمان.
- `test/`: آزمون‌های واحد و widget موجود.

## تغییرات اخیر مرتبط

1. اصلاح persistence و timezone در ویرایش جلسهٔ تاریخچه.
2. صف مرور سه‌گانهٔ عقب‌افتاده، امروز و آتی زیر تایمر.
3. چیپ شمارنده با ارقام فارسی، overflow `۹۹+` و توکن‌های روشن/تاریک.
4. اضافه‌شدن گزینهٔ «این جلسه به‌عنوان مرور در نظر گرفته شود» به شروع رکورد.
5. اضافه‌شدن ستون `counts_as_review` در schema و migration دیتابیس.
6. **اصلاح‌شده در بازبینی دسکتاپ:** برخلاف ادعای قبلی این سند، آمار و فعالیت روزانه هرگز بر اساس `counts_as_review` فیلتر نمی‌شدند — این ستون فقط تعیین می‌کند که آیا یک جلسه وارد صف مرور می‌شود یا نه؛ کارت‌های امروز/هفته/ماه، heatmap و نمودار روند همیشه **همهٔ** جلسات فعال را حساب می‌کنند، صرف‌نظر از این تیک. زیرمتن سوییچ در تب مرور نیز مطابق همین واقعیت اصلاح شد. جدا از این، یک باگ واقعی هم رفع شد: `getPeriodSummary`/`getDailyActivity` فقط `review_sessions.deleted_at` را چک می‌کردند و `lessons.deleted_at` را نه — یعنی حذف یک درس، جلسات آن را از تاریخچه و آمار کل حذف می‌کرد ولی در کارت‌های امروز/هفته/ماه و heatmap باقی می‌ماند. هر دو کوئری اکنون از یک پیش‌شرط مشترک (`ReviewRepository._activeSessions`) استفاده می‌کنند که هر دو جدول را چک می‌کند.

## اصلاحات نسخهٔ ۱.۵.۱۰ (بازبینی کد)

مواردی که در این بازبینی رفع شده‌اند و بهتر است دوباره regression آن‌ها بررسی شود:

1. **باکت‌بندی روزها بر مبنای تقویم محلی** — `getDailyActivity` قبلاً با `date(start_time)` در SQLite گروه‌بندی می‌کرد که روز UTC است؛ با اختلاف ۳:۳۰+ ایران، جلسات قبل از ۳:۳۰ به روز قبل می‌رفتند و جلسات آخر شب از بازه بیرون می‌افتادند.
2. **ساعت اوج مطالعه** — `DateTime.parse().hour` روی رشتهٔ UTC ساعت UTC می‌داد ولی به‌عنوان ساعت محلی نمایش داده می‌شد.
3. **شروع هفته از شنبه** — قبلاً دوشنبه بود (`startOfIranianWeek`).
4. **حفظ مدت فعال در ویرایش** — `ReviewRepository.update` مدت را از فاصلهٔ wall-clock بازمحاسبه می‌کرد و زمان توقف‌ها را به آمار اضافه می‌کرد.
5. **ذخیرهٔ جلسه پیش از پاک‌کردن تایمر** — در `ActiveReviewViewModel.stop` اگر insert خطا می‌داد، جلسه از قبل پاک شده بود.
6. **`notifyListeners` بعد از `dispose`** — `AppViewModel.refresh` با محافظ `_disposed` و توکن مقابل refreshهای هم‌زمان.
7. **تراکنش و شمارش درست در sync** — اعمال تغییرات داخل یک transaction، تشخیص تعارض برای مرورها، تأیید صریح برای حذف‌های ابری، و شمارش `skipped`.
8. **بازگردانی پشتیبان** — `restoreBackup`/`localBackups` اضافه شد؛ قبلاً payload فقط نوشته می‌شد و هیچ کدی آن را نمی‌خواند.
9. **کارایی** — حذف queryهای تکراری در `refresh`، ایندکس‌های ترکیبی، backfill یک‌بارهٔ راه‌انداز، و انتقال jsonEncode/CSV/XLSX به isolate جداگانه.

## انتظار از بازبینی

لطفاً ابتدا خطاهای compile/analyze، ناسازگاری migration، شکستن APIهای موجود و مشکلات احتمالی sync را بررسی کنید. سپس کیفیت RTL و bidi، قالب ارقام فارسی، عملکرد refresh، منطق timer، و regressionهای احتمالی را بررسی کنید. هر یافته را با مسیر فایل، شمارهٔ خط تقریبی، شدت و پیشنهاد اصلاح گزارش دهید.

## فرمان‌های پیشنهادی

```bash
flutter pub get
flutter analyze
flutter test
```

این archive عمداً شامل خروجی Windows، build، cache، فایل‌های محلی Android، previewها و فایل‌های release نیست. کلید یا credential واقعی نیز نباید در archive قرار گیرد.
