import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/config/app_config.dart';
import '../../../core/logging/app_logger.dart';
import '../../../shared/data/exceptions.dart';

/// The daily reminder preference: on/off plus the local time of day.
class ReminderSettings {
  const ReminderSettings({
    required this.enabled,
    required this.hour,
    required this.minute,
  });

  static const ReminderSettings defaults =
      ReminderSettings(enabled: false, hour: 20, minute: 0);

  final bool enabled;
  final int hour;
  final int minute;

  @override
  bool operator ==(Object other) =>
      other is ReminderSettings &&
      other.enabled == enabled &&
      other.hour == hour &&
      other.minute == minute;

  @override
  int get hashCode => Object.hash(enabled, hour, minute);

  @override
  String toString() =>
      'ReminderSettings(enabled: $enabled, hour: $hour, minute: $minute)';
}

/// The notification half of the reminder, kept behind an interface so the
/// preference and scheduling rules can be tested without platform plugins.
abstract interface class ReminderScheduler {
  /// Replaces every reminder this app scheduled with [times] (absolute local
  /// instants). Must not touch notifications from other features.
  Future<void> replaceDailyReminders(List<DateTime> times);

  /// Cancels only the reminders this app scheduled.
  Future<void> cancelDailyReminders();
}

/// Real scheduler backed by `flutter_local_notifications`.
///
/// Windows does not repeat a `zonedSchedule` call even when
/// `matchDateTimeComponents` is given, and `periodicallyShow` is unsupported
/// there. The service therefore schedules a rolling window of one-shot
/// reminders, refreshed at startup and whenever the setting changes. Each
/// slot has its own stable id so disabling or changing the time can cancel
/// every old slot, including on unpackaged Windows builds where `groupName`
/// makes cancellation work.
class LocalNotificationReminderScheduler implements ReminderScheduler {
  LocalNotificationReminderScheduler({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const int firstNotificationId = 9400;
  static const int scheduleWindowDays = 30;

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'daily_reminder',
      'یادآوری روزانه',
      channelDescription: 'یادآوری روزانهٔ مرور درس‌ها',
    ),
    windows: WindowsNotificationDetails(),
  );

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  bool _timeZonesInitialized = false;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    if (!_timeZonesInitialized) {
      tz_data.initializeTimeZones();
      _timeZonesInitialized = true;
    }
    final initialized = await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
        macOS: DarwinInitializationSettings(),
        linux:
            LinuxInitializationSettings(defaultActionName: AppConfig.appName),
        windows: WindowsInitializationSettings(
          appName: AppConfig.appName,
          appUserModelId: 'AlirezaHonarvar.StudyReviewTracker',
          guid: 'c3c0f9d4-6c7d-4e2b-9d7a-2b1a5f8e4c10',
          groupName: 'study-review-tracker-reminders',
        ),
      ),
    );
    if (initialized == false) {
      throw StateError('سامانهٔ اعلان دستگاه آماده نشد');
    }
    _initialized = true;
  }

  @override
  Future<void> replaceDailyReminders(List<DateTime> times) async {
    await _ensureInitialized();
    await cancelDailyReminders();
    try {
      for (var i = 0; i < times.length && i < scheduleWindowDays; i++) {
        await _plugin.zonedSchedule(
          id: firstNotificationId + i,
          title: 'یادآور مرور روزانه',
          body: 'برنامهٔ مرور و درس‌های امروزت را ببین.',
          scheduledDate: tz.TZDateTime.from(times[i], tz.UTC),
          notificationDetails: _details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    } catch (_) {
      // Never leave a half-scheduled window behind: if one slot fails, remove
      // every slot this call may already have written before surfacing the
      // error to the service.
      try {
        await cancelDailyReminders();
      } catch (cleanupError) {
        AppLogger.instance.warning(
          'Cleaning up a failed daily reminder schedule failed',
          error: cleanupError,
        );
      }
      rethrow;
    }
  }

  @override
  Future<void> cancelDailyReminders() async {
    await _ensureInitialized();
    for (var i = 0; i < scheduleWindowDays; i++) {
      await _plugin.cancel(id: firstNotificationId + i);
    }
  }
}

/// Owns the daily reminder preference, its validation, scheduling and the
/// rolling-window refresh. One service so the menu dialog, startup refresh
/// and persisted state can never disagree.
class ReminderService {
  ReminderService({
    ReminderScheduler? scheduler,
    DateTime Function()? now,
  })  : _scheduler = scheduler ?? LocalNotificationReminderScheduler(),
        _now = now ?? DateTime.now;

  static const int scheduleWindowDays = 30;
  static const String _enabledKey = 'daily_reminder_enabled';
  static const String _hourKey = 'daily_reminder_hour';
  static const String _minuteKey = 'daily_reminder_minute';

  final ReminderScheduler _scheduler;
  final DateTime Function() _now;

  /// Reads the saved preference. Corrupt or out-of-range stored values fall
  /// back to a safe hour/minute instead of breaking the menu or scheduling at
  /// an impossible time.
  Future<ReminderSettings> loadSettings() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final enabled = preferences.getBool(_enabledKey) ?? false;
      final storedHour = preferences.getInt(_hourKey);
      final storedMinute = preferences.getInt(_minuteKey);
      final hour = storedHour != null && storedHour >= 0 && storedHour <= 23
          ? storedHour
          : ReminderSettings.defaults.hour;
      final minute =
          storedMinute != null && storedMinute >= 0 && storedMinute <= 59
              ? storedMinute
              : ReminderSettings.defaults.minute;
      return ReminderSettings(enabled: enabled, hour: hour, minute: minute);
    } catch (error) {
      AppLogger.instance.warning(
        'Reading daily reminder settings failed',
        error: error,
      );
      return ReminderSettings.defaults;
    }
  }

  /// Validates and saves a new setting, scheduling or cancelling the actual
  /// notifications first. On a scheduling error the old schedule is restored
  /// best-effort and nothing is persisted, so the UI can show the failure
  /// without leaving the stored preference and the OS schedule out of step.
  Future<void> setDailyReminder({
    required bool enabled,
    required int hour,
    required int minute,
  }) async {
    _validate(hour, minute);
    final previous = await loadSettings();
    final next = ReminderSettings(enabled: enabled, hour: hour, minute: minute);
    if (enabled) {
      try {
        await _scheduler.replaceDailyReminders(_timesFor(hour, minute));
      } catch (error) {
        AppLogger.instance.warning(
          'Scheduling daily reminder failed',
          error: error,
        );
        await _restoreSchedule(previous);
        throw const ValidationException(
          'فعال کردن یادآوری روزانه ناموفق بود. دسترسی اعلان‌های سیستم را '
          'بررسی کنید و دوباره تلاش کنید.',
        );
      }
    } else {
      try {
        await _scheduler.cancelDailyReminders();
      } catch (error) {
        AppLogger.instance.warning(
          'Cancelling daily reminder failed',
          error: error,
        );
        throw const ValidationException(
          'خاموش کردن یادآوری روزانه ناموفق بود. دوباره تلاش کنید.',
        );
      }
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(_enabledKey, next.enabled);
      await preferences.setInt(_hourKey, next.hour);
      await preferences.setInt(_minuteKey, next.minute);
    } catch (error) {
      AppLogger.instance.warning(
        'Saving daily reminder settings failed',
        error: error,
      );
      await _restoreSchedule(previous);
      throw const ValidationException(
        'ذخیرهٔ تنظیم یادآوری روزانه ناموفق بود. دوباره تلاش کنید.',
      );
    }
  }

  /// Refreshes the rolling window at startup when the reminder is enabled.
  /// Throws a user-presentable [ValidationException] when the OS scheduler
  /// refuses, so the shell can show that instead of failing silently.
  Future<ReminderSettings> refreshIfEnabled() async {
    final settings = await loadSettings();
    if (!settings.enabled) return settings;
    try {
      await _scheduler.replaceDailyReminders(
        _timesFor(settings.hour, settings.minute),
      );
      return settings;
    } catch (error) {
      AppLogger.instance.warning(
        'Refreshing daily reminder schedule failed',
        error: error,
      );
      throw const ValidationException(
        'به‌روزرسانی یادآوری روزانه ناموفق بود. برنامه را دوباره باز کنید یا '
        'یادآوری را از منو خاموش و روشن کنید.',
      );
    }
  }

  Future<void> _restoreSchedule(ReminderSettings previous) async {
    try {
      if (previous.enabled) {
        await _scheduler.replaceDailyReminders(
          _timesFor(previous.hour, previous.minute),
        );
      } else {
        await _scheduler.cancelDailyReminders();
      }
    } catch (error) {
      AppLogger.instance.warning(
        'Restoring the previous daily reminder schedule failed',
        error: error,
      );
    }
  }

  List<DateTime> _timesFor(int hour, int minute) => nextOccurrences(
        now: _now(),
        hour: hour,
        minute: minute,
      );

  void _validate(int hour, int minute) {
    if (hour < 0 || hour > 23) {
      throw const ValidationException('ساعت باید بین ۰ تا ۲۳ باشد.');
    }
    if (minute < 0 || minute > 59) {
      throw const ValidationException('دقیقه باید بین ۰ تا ۵۹ باشد.');
    }
  }

  /// The next [days] local calendar occurrences of [hour]:[minute], starting
  /// today when that moment is still ahead and tomorrow otherwise. Calendar
  /// fields are built day by day so a month/year boundary is handled by
  /// [DateTime] itself.
  @visibleForTesting
  static List<DateTime> nextOccurrences({
    required DateTime now,
    required int hour,
    required int minute,
    int days = scheduleWindowDays,
  }) {
    var first = DateTime(now.year, now.month, now.day, hour, minute);
    if (!first.isAfter(now)) {
      first = DateTime(now.year, now.month, now.day + 1, hour, minute);
    }
    return [
      for (var day = 0; day < days; day++)
        DateTime(first.year, first.month, first.day + day, hour, minute),
    ];
  }
}
