import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/statistics/widgets/ai_pattern_panels.dart';
import 'package:study_review_tracker/features/statistics/widgets/lesson_detail_sheet.dart';

/// `FSRSState.lapses` was counted on every replay and read by nothing. These
/// tests pin the one surface that reads it: which lesson it names, the bar it
/// has to clear, and the card's copy.
void main() {
  final service = AnalyticsService();
  const fsrs = FSRS();
  final now = DateTime(2026, 10, 6, 12);

  Lesson lesson(int id, String name) => Lesson(
        lessonId: id,
        name: name,
        createdAt: DateTime(2026, 1, 1).toUtc().toIso8601String(),
      );

  OverallStats stats({required int reviews}) {
    const summary = PeriodSummary(
      label: 'Today',
      reviewCount: 0,
      totalSeconds: 0,
    );
    return OverallStats(
      totalLessons: 2,
      totalReviews: reviews,
      totalSeconds: reviews * 1800,
      mostReviewed: null,
      perLesson: const [],
      today: summary,
      thisWeek: summary,
      thisMonth: summary,
    );
  }

  /// A graded chain ending [endDaysAgo] before [now], one review per
  /// [gapDays], with the grades the caller recorded in order.
  ({List<SessionDigest> digests, List<ReviewSession> rated}) history({
    int lessonId = 1,
    required List<int?> qualities,
    int gapDays = 10,
    int endDaysAgo = 90,
  }) {
    final lastStart = now.subtract(Duration(days: endDaysAgo));
    final digests = <SessionDigest>[];
    final rated = <ReviewSession>[];
    for (var i = 0; i < qualities.length; i++) {
      final start = lastStart.subtract(
        Duration(days: gapDays * (qualities.length - 1 - i)),
      );
      final end = start.add(const Duration(minutes: 30));
      digests.add(
        SessionDigest(
          lessonId: lessonId,
          startedAt: start,
          durationSeconds: 1800,
        ),
      );
      rated.add(
        ReviewSession(
          lessonId: lessonId,
          startTime: start.toIso8601String(),
          endTime: end.toIso8601String(),
          durationSeconds: 1800,
          countsAsReview: true,
          quality: qualities[i],
          createdAt: start.toIso8601String(),
        ),
      );
    }
    return (digests: digests, rated: rated);
  }

  AnalyticsInsights insightsFor(
    ({List<SessionDigest> digests, List<ReviewSession> rated}) data, {
    Map<int, FSRS>? fsrsByLesson,
  }) =>
      service.calculateInsights(
        sessions: data.digests,
        dailyActivity: const [],
        overallStats: stats(reviews: data.digests.length),
        lessons: [lesson(1, 'شیمی'), lesson(2, 'ریاضی')],
        now: now,
        fsrs: fsrs,
        fsrsByLesson: fsrsByLesson,
        ratedSessions: data.rated,
      );

  test('a lesson forgotten twice and now at risk is named', () {
    final insights = insightsFor(
      history(qualities: const [0, 1, 0]),
    );

    expect(insights.strugglingLessons, hasLength(1));
    final entry = insights.strugglingLessons.single;
    expect(entry.lessonId, 1);
    expect(entry.lapses, 2);
    expect(entry.retentionEstimate, lessThan(0.6));
    expect(entry.message, contains('شیمی'));
    expect(entry.message, contains('بار فراموش'));
    // The recency clause prints the Jalali date beside the elapsed days, so
    // «۳ روز پیش» alone can no longer be the only calendar context.
    expect(entry.message, contains(RegExp(r'[۰-۹]{4}/[۰-۹]{2}/[۰-۹]{2}')));
    expect(entry.suggestion, contains('کوتاه'));
  });

  test('a lesson with its own curve carries its provenance', () {
    final insights = insightsFor(
      history(qualities: const [0, 1, 0]),
      fsrsByLesson: {1: const FSRS()},
    );

    final memory = insights.lessonMemory[1]!;
    expect(memory.personalized, isTrue);
    expect(memory.difficultyNote, contains('مدل شخصی'));
    // The card reads the same record, so it says the same thing.
    expect(
      insights.strugglingLessons.single.difficultyNote,
      memory.difficultyNote,
    );
  });

  test('an aggregate fit is not labelled personal', () {
    final insights = insightsFor(history(qualities: const [0, 1, 0]));

    expect(insights.lessonMemory[1]!.personalized, isFalse);
    expect(
      insights.lessonMemory[1]!.difficultyNote,
      isNot(contains('مدل شخصی')),
    );
  });

  test('the card and the sheet read one memory, not two', () {
    final insights = insightsFor(history(qualities: const [0, 1, 0]));

    final card = insights.strugglingLessons.single;
    final memory = insights.lessonMemory[card.lessonId];
    expect(memory, isNotNull);
    // Same replay, so the two surfaces cannot describe different states.
    expect(memory!.lapses, card.lapses);
    expect(memory.difficulty, card.difficulty);
    expect(memory.difficultyNote, card.difficultyNote);
  });

  test('a lesson with history but no lapses still has a difficulty', () {
    final insights = insightsFor(history(qualities: const [3, 3, 3]));

    expect(insights.strugglingLessons, isEmpty);
    expect(insights.lessonMemory[1]?.difficulty, greaterThan(1.0));
  });

  test('a lesson the replay never reached has no memory at all', () {
    final insights = insightsFor(history(qualities: const [3]));

    expect(insights.lessonMemory[1], isNull);
  });

  test("a named lesson also carries the model's own difficulty", () {
    final insights = insightsFor(history(qualities: const [0, 1, 0]));

    final entry = insights.strugglingLessons.single;
    // The same replay that counts lapses already carries difficulty; until
    // now only the lapse count reached the screen.
    expect(entry.difficulty, greaterThan(1.0));
    expect(entry.difficulty, lessThanOrEqualTo(10.0));
    expect(entry.difficultyNote, contains('از ۱۰'));
    expect(RegExp('[0-9]').hasMatch(entry.difficultyNote), isFalse);
  });

  test('one forgotten review is not a pattern', () {
    final insights = insightsFor(
      history(qualities: const [1, 1, 0, 1, 1]),
    );

    expect(insights.strugglingLessons, isEmpty);
  });

  test('a lesson that is not at risk today is not named', () {
    // Three lapses, but the chain ends inside the same day as the reference:
    // the memory state is recent, so nothing is slipping right now.
    final insights = insightsFor(
      history(qualities: const [0, 1, 0, 1, 0, 1], endDaysAgo: 0),
    );

    expect(
      insights.strugglingLessons.where((entry) => entry.lessonId == 1),
      isEmpty,
    );
  });

  testWidgets('the card and the sheet print one number for one lesson', (
    tester,
  ) async {
    final insights = insightsFor(history(qualities: const [0, 1, 0]));
    final struggling = insights.strugglingLessons.single;
    final memory = insights.lessonMemory[struggling.lessonId]!;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Column(
                children: [
                  StrugglingLessonsPanel(
                    lessons: insights.strugglingLessons,
                  ),
                  LessonDetailSheet(
                    lesson: LessonRangeStats(
                      lessonId: struggling.lessonId,
                      name: struggling.lessonName,
                      totalSeconds: 3600,
                      reviewCount: 2,
                      lastReviewed: null,
                    ),
                    dailyMinutes: const [10.0, 0.0],
                    peakHour: null,
                    memory: memory,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // One sentence, printed twice: the card filters the map, the sheet looks its
    // own lesson up in it, so neither can invent a second difficulty.
    final printed = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .where((text) => text == memory.difficultyNote)
        .length;
    expect(printed, 2);
  });

  testWidgets(
      'the card reads the reason, the next step, and Persian digits only',
      (tester) async {
    final insights = insightsFor(history(qualities: const [0, 1, 0]));
    expect(insights.strugglingLessons, isNotEmpty);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: StrugglingLessonsPanel(
              lessons: insights.strugglingLessons,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('درس‌های سخت'), findsOneWidget);
    expect(
      find.textContaining(insights.strugglingLessons.single.difficultyNote),
      findsOneWidget,
    );
    expect(
      find.textContaining(insights.strugglingLessons.single.message),
      findsOneWidget,
    );

    final printed = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .join(' ');
    expect(RegExp('[0-9]').hasMatch(printed), isFalse);
  });
}
