import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/study_archetype_service.dart';

// The archetype clusterer must read patterns like a human reading the calendar:
// weekends-only, every-day-short, every-day-long, and bursty-with-gaps each
// come back under their own label, deterministically, or refuse when the
// history is too thin to say anything.
void main() {
  DailyActivity act(DateTime date, int minutes) {
    return DailyActivity(
      date: date,
      reviewCount: 1,
      totalSeconds: minutes * 60,
    );
  }

  SessionDigest ses(DateTime date, int minutes, {int hour = 21}) {
    return SessionDigest(
      lessonId: 1,
      startedAt: DateTime(date.year, date.month, date.day, hour),
      durationSeconds: minutes * 60,
    );
  }

  test('an empty history gets no archetype', () {
    final out = const StudyArchetypeService().classify(
      dailyActivity: const [],
      sessions: const [],
      now: DateTime(2026, 10, 1),
    );
    expect(out, isNull);
  });

  test('a history shorter than two weeks gets no archetype', () {
    final daily = [
      for (var i = 0; i < 5; i++) act(DateTime(2026, 9, 1 + i), 45),
    ];
    final out = const StudyArchetypeService().classify(
      dailyActivity: daily,
      sessions: [
        for (var i = 0; i < 5; i++) ses(DateTime(2026, 9, 1 + i), 45),
      ],
      now: DateTime(2026, 9, 20),
    );
    expect(out, isNull);
  });

  test('a sparse history inside a long span gets no archetype', () {
    // Twenty calendar days but only three active ones: not enough votes.
    final daily = [
      act(DateTime(2026, 9, 1), 30),
      act(DateTime(2026, 9, 8), 30),
      act(DateTime(2026, 9, 15), 30),
    ];
    final out = const StudyArchetypeService().classify(
      dailyActivity: daily,
      sessions: const [],
      now: DateTime(2026, 9, 20),
    );
    expect(out, isNull);
  });

  test('zero minutes everywhere gets no archetype', () {
    final daily = [
      for (var i = 0; i < 20; i++) act(DateTime(2026, 9, 1 + i), 0),
    ];
    final out = const StudyArchetypeService().classify(
      dailyActivity: daily,
      sessions: const [],
      now: DateTime(2026, 9, 20),
    );
    expect(out, isNull);
  });

  test('same short steady daily study reads as the habitual pattern', () {
    final daily = [
      for (var i = 0; i < 30; i++) act(DateTime(2026, 9, 1 + i), 45),
    ];
    final sessions = [
      for (var i = 0; i < 30; i++) ses(DateTime(2026, 9, 1 + i), 45),
    ];
    final out = const StudyArchetypeService().classify(
      dailyActivity: daily,
      sessions: sessions,
      now: DateTime(2026, 10, 5),
    );
    expect(out, isNotNull);
    expect(out!.kind, ArchetypeKind.habitual);
    expect(out.confidence, greaterThan(0.5));
    expect(out.title, 'عادتی');
    expect(out.description, contains('عادتی'));
  });

  test('long daily study reads as the marathoner pattern', () {
    final daily = [
      for (var i = 0; i < 30; i++) act(DateTime(2026, 9, 1 + i), 120),
    ];
    final sessions = [
      for (var i = 0; i < 30; i++) ses(DateTime(2026, 9, 1 + i), 120),
    ];
    final out = const StudyArchetypeService().classify(
      dailyActivity: daily,
      sessions: sessions,
      now: DateTime(2026, 10, 5),
    );
    expect(out!.kind, ArchetypeKind.marathoner);
    expect(out.title, 'استوار');
  });

  test('monthly long study reads as the sprinter pattern', () {
    // Every fifth day for sixty days: short bursts, wide gaps.
    final daily = [
      for (var i = 0; i < 12; i++) act(DateTime(2026, 8, 1 + i * 5), 30),
    ];
    final sessions = [
      for (var i = 0; i < 12; i++) ses(DateTime(2026, 8, 1 + i * 5), 30),
    ];
    final out = const StudyArchetypeService().classify(
      dailyActivity: daily,
      sessions: sessions,
      now: DateTime(2026, 10, 10),
    );
    expect(out!.kind, ArchetypeKind.sprinter);
    expect(out.description, contains('۵'));
  });

  test('thursday-friday-only study reads as the weekend pattern', () {
    // Eight full Persian weeks: Saturday through Wednesday stay empty,
    // Thursday carries 60 minutes, Friday carries 90.
    final daily = <DailyActivity>[];
    final sessions = <SessionDigest>[];
    var date = DateTime(2026, 8, 1); // a Saturday
    for (var week = 0; week < 8; week++) {
      for (var day = 0; day < 7; day++) {
        final d = date.add(Duration(days: week * 7 + day));
        final minutes = switch (d.weekday) {
          DateTime.thursday => 60,
          DateTime.friday => 90,
          _ => 0,
        };
        daily.add(act(d, minutes));
        if (minutes > 0) sessions.add(ses(d, minutes));
      }
    }
    final out = const StudyArchetypeService().classify(
      dailyActivity: daily,
      sessions: sessions,
      now: DateTime(2026, 10, 15),
    );
    expect(out!.kind, ArchetypeKind.weekendWarrior);
    expect(out.description, contains('آخر هفته'));
  });

  test('the same history always clusters to the same archetype', () {
    final daily = [
      for (var i = 0; i < 30; i++) act(DateTime(2026, 9, 1 + i), 60),
    ];
    final sessions = [
      for (var i = 0; i < 30; i++) ses(DateTime(2026, 9, 1 + i), 30),
      for (var i = 0; i < 30; i++) ses(DateTime(2026, 9, 1 + i), 30, hour: 9),
    ];
    final service = const StudyArchetypeService();
    final first = service.classify(
      dailyActivity: daily,
      sessions: sessions,
      now: DateTime(2026, 10, 10),
    )!;
    final second = service.classify(
      dailyActivity: daily,
      sessions: sessions,
      now: DateTime(2026, 10, 10),
    )!;
    expect(first.toString(), equals(second.toString()));
  });
}
