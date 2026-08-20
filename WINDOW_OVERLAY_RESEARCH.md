# معماری کنترل شناور همیشه‌روی Windows

## منابع بررسی‌شده

1. [desktop_multi_window 0.3.0](https://pub.dev/packages/desktop_multi_window)
2. [window_manager 0.5.2](https://pub.dev/packages/window_manager)

## تصمیم معماری

کنترل داخل پنجرهٔ اصلی نمی‌تواند هنگام استفاده از VLC یا نرم‌افزارهای دیگر دیده شود، زیرا در محدودهٔ پنجرهٔ برنامه رسم می‌شود. راه‌حل انتخابی ایجاد یک پنجرهٔ Flutter مستقل با `desktop_multi_window` است.

پنجرهٔ دوم با نوع `review-overlay` ایجاد می‌شود، بدون نوار عنوان، در taskbar نمایش داده نمی‌شود، و با `window_manager` روی حالت همیشه‌رو تنظیم می‌شود. وضعیت و فرمان‌ها از طریق `WindowMethodChannel` بین پنجرهٔ اصلی و پنجرهٔ کنترل جابه‌جا می‌شوند.

## نکتهٔ Windows

طبق مستندات desktop_multi_window، لازم است در `windows/runner/flutter_window.cpp` یک callback ثبت شود تا افزونه‌ها برای Flutter Engine ایجادشده در پنجرهٔ دوم هم ثبت شوند. این کار برای window_manager و ارتباط پنجره‌ها الزامی است.

## تعامل

- شروع Review: ایجاد یا نمایش پنجرهٔ overlay؛ ارسال نام درس، زمان، و وضعیت اجرا.
- Pause / Resume / Stop: پنجرهٔ overlay پیام فرمان را به پنجرهٔ اصلی می‌فرستد.
- تغییر وضعیت: پنجرهٔ اصلی snapshot تازه را به overlay ارسال می‌کند.
- پایان، لغو، یا بستن برنامه: پنجرهٔ overlay پنهان می‌شود.
