import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/features/reminders/services/reminder_service.dart';

class _FakeReminderScheduler implements ReminderScheduler {
  final List<List<DateTime>> replaced = [];
  int cancelCalls = 0;
  bool failNextReplace = false;
  bool failNextCancel = false;

  @override
  Future<void> replaceDailyReminders(List<DateTime> times) async {
    if (failNextReplace) {
      failNextReplace = false;
      throw StateError('plugin failed');
    }
    replaced.add(List<DateTime>.unmodifiable(times));
  }

  @override
  Future<void> cancelDailyReminders() async {
    if (failNextCancel) {
      failNextCancel = false;
      throw StateError('cancel failed');
    }
    cancelCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeReminderScheduler scheduler;
  final fixedNow = DateTime(2026, 12, 18, 6, 30);

  ReminderService buildService() =>
      ReminderService(scheduler: scheduler, now: () => fixedNow);

  setUp(() {
    scheduler = _FakeReminderScheduler();
    SharedPreferences.setMockInitialValues({});
  });

  test('defaults are off at 20:00 and corrupt stored values fall back safely',
      () async {
    final service = buildService();
    expect(await service.loadSettings(), ReminderSettings.defaults);

    SharedPreferences.setMockInitialValues({
      'daily_reminder_enabled': true,
      'daily_reminder_hour': 99,
      'daily_reminder_minute': -3,
    });
    expect(
      await service.loadSettings(),
      const ReminderSettings(enabled: true, hour: 20, minute: 0),
    );

    SharedPreferences.setMockInitialValues({
      'daily_reminder_enabled': true,
      'daily_reminder_hour': 'not-a-number',
      'daily_reminder_minute': 15,
    });
    expect(await service.loadSettings(), ReminderSettings.defaults);
  });

  test('next occurrences start today when ahead and tomorrow when passed', () {
    final ahead = ReminderService.nextOccurrences(
      now: DateTime(2026, 12, 31, 21, 15),
      hour: 22,
      minute: 30,
      days: 3,
    );
    expect(ahead, [
      DateTime(2026, 12, 31, 22, 30),
      DateTime(2027, 1, 1, 22, 30),
      DateTime(2027, 1, 2, 22, 30),
    ]);

    final passed = ReminderService.nextOccurrences(
      now: DateTime(2026, 12, 31, 21, 15),
      hour: 20,
      minute: 0,
      days: 2,
    );
    expect(passed, [
      DateTime(2027, 1, 1, 20, 0),
      DateTime(2027, 1, 2, 20, 0),
    ]);

    final equal = ReminderService.nextOccurrences(
      now: DateTime(2026, 8, 20, 20, 0),
      hour: 20,
      minute: 0,
      days: 1,
    );
    expect(equal.single, DateTime(2026, 8, 21, 20, 0));
  });

  test('enabling schedules a 30-day rolling window and persists the time',
      () async {
    final service = buildService();

    await service.setDailyReminder(enabled: true, hour: 7, minute: 30);

    expect(scheduler.replaced, hasLength(1));
    final times = scheduler.replaced.single;
    expect(times, hasLength(ReminderService.scheduleWindowDays));
    expect(times.first, DateTime(2026, 12, 18, 7, 30));
    expect(times.last, DateTime(2027, 1, 16, 7, 30));
    expect(
      await service.loadSettings(),
      const ReminderSettings(enabled: true, hour: 7, minute: 30),
    );
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('daily_reminder_enabled'), isTrue);
    expect(preferences.getInt('daily_reminder_hour'), 7);
    expect(preferences.getInt('daily_reminder_minute'), 30);
  });

  test('changing time replaces the schedule and disabling cancels it',
      () async {
    final service = buildService();
    await service.setDailyReminder(enabled: true, hour: 8, minute: 0);

    await service.setDailyReminder(enabled: true, hour: 9, minute: 15);
    expect(scheduler.replaced, hasLength(2));
    expect(scheduler.replaced.last.first, DateTime(2026, 12, 18, 9, 15));

    await service.setDailyReminder(enabled: false, hour: 9, minute: 15);
    expect(scheduler.cancelCalls, 1);
    expect(
      await service.loadSettings(),
      const ReminderSettings(enabled: false, hour: 9, minute: 15),
    );
  });

  test('an invalid hour or minute is refused before scheduling or saving',
      () async {
    final service = buildService();
    await service.setDailyReminder(enabled: true, hour: 8, minute: 0);

    await expectLater(
      service.setDailyReminder(enabled: true, hour: 24, minute: 0),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('ساعت'),
        ),
      ),
    );
    await expectLater(
      service.setDailyReminder(enabled: true, hour: 8, minute: 60),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('دقیقه'),
        ),
      ),
    );

    expect(scheduler.replaced, hasLength(1));
    expect(scheduler.cancelCalls, 0);
    expect(
      await service.loadSettings(),
      const ReminderSettings(enabled: true, hour: 8, minute: 0),
    );
  });

  test('a scheduling failure restores the previous schedule and keeps data',
      () async {
    final service = buildService();
    await service.setDailyReminder(enabled: true, hour: 8, minute: 0);
    scheduler.failNextReplace = true;

    await expectLater(
      service.setDailyReminder(enabled: true, hour: 9, minute: 0),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('فعال کردن یادآوری روزانه ناموفق بود'),
        ),
      ),
    );

    expect(scheduler.replaced, hasLength(2));
    expect(scheduler.replaced.last.first, DateTime(2026, 12, 18, 8, 0));
    expect(
      await service.loadSettings(),
      const ReminderSettings(enabled: true, hour: 8, minute: 0),
    );
  });

  test('a scheduling failure from disabled state cancels partial slots',
      () async {
    final service = buildService();
    scheduler.failNextReplace = true;

    await expectLater(
      service.setDailyReminder(enabled: true, hour: 9, minute: 0),
      throwsA(isA<ValidationException>()),
    );

    expect(scheduler.replaced, isEmpty);
    expect(scheduler.cancelCalls, 1);
    expect(await service.loadSettings(), ReminderSettings.defaults);
  });

  test('a cancel failure keeps the reminder enabled and reports it', () async {
    final service = buildService();
    await service.setDailyReminder(enabled: true, hour: 8, minute: 0);
    scheduler.failNextCancel = true;

    await expectLater(
      service.setDailyReminder(enabled: false, hour: 8, minute: 0),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('خاموش کردن یادآوری روزانه ناموفق بود'),
        ),
      ),
    );

    expect(
      await service.loadSettings(),
      const ReminderSettings(enabled: true, hour: 8, minute: 0),
    );
  });

  test('startup refresh reschedules only when enabled and reports failures',
      () async {
    final service = buildService();
    expect(await service.refreshIfEnabled(), ReminderSettings.defaults);
    expect(scheduler.replaced, isEmpty);

    SharedPreferences.setMockInitialValues({
      'daily_reminder_enabled': true,
      'daily_reminder_hour': 6,
      'daily_reminder_minute': 45,
    });
    final settings = await service.refreshIfEnabled();
    expect(settings.enabled, isTrue);
    expect(scheduler.replaced, hasLength(1));
    expect(scheduler.replaced.single.first, DateTime(2026, 12, 18, 6, 45));

    scheduler.failNextReplace = true;
    await expectLater(
      service.refreshIfEnabled(),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('به‌روزرسانی یادآوری روزانه ناموفق بود'),
        ),
      ),
    );
    expect(scheduler.replaced, hasLength(1));
  });
}
