import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/models/range_stats.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/widgets/stats/ai_pattern_panels.dart';
import 'package:study_review_tracker/widgets/stats/lesson_detail_sheet.dart';

/// One lesson difficulty, one reading: whatever surface prints it - the
/// struggling card, the lesson sheet, or a caller formatting it directly - has
/// to show the same clamped, Persian number. These tests pin the edges the
/// model cannot produce but a corrupted state or a future model could.
void main() {
  const memory = LessonMemory(lapses: 3, difficulty: 9.6);

  StrugglingLesson strugglingWith(double difficulty, {int lapses = 3}) =>
      StrugglingLesson(
        lessonId: 3,
        lessonName: 'زیست‌شناسی',
        lapses: lapses,
        daysSinceLastReview: 20,
        retentionEstimate: 0.42,
        difficulty: difficulty,
        message: '«زیست‌شناسی» ۳ بار فراموش شده',
        suggestion: 'بازه را کوتاه کن',
      );

  Future<void> pumpSheet(
    WidgetTester tester, {
    LessonMemory? memory,
    double scale = 1.0,
    Size size = const Size(320, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LessonDetailSheet(
            lesson: const LessonRangeStats(
              lessonId: 3,
              name: 'زیست‌شناسی',
              totalSeconds: 7200,
              reviewCount: 6,
              lastReviewed: null,
            ),
            dailyMinutes: const [10.0, 0.0],
            peakHour: 9,
            memory: memory,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  List<String> printed(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data)
      .whereType<String>()
      .toList();

  bool hasLatinDigit(String text) => RegExp('[0-9]').hasMatch(text);

  test('the note carries the reading, clamped to the 1-10 scale', () {
    // Independent worked examples: 0.4 is below the scale, 12.7 above it, and
    // 9.666... is a value the model can actually produce.
    expect(faDifficultyNote(9.6), contains('۹٫۶'));
    expect(faDifficultyNote(0.4), contains('۱٫۰'));
    expect(faDifficultyNote(12.7), contains('۱۰٫۰'));
    expect(faDifficultyNote(9.66666), contains('۹٫۷'));
  });

  test('no out-of-range reading ever reaches the screen', () {
    for (final value in [0.4, -3.0, 12.7, 40.0]) {
      final note = faDifficultyNote(value);
      expect(hasLatinDigit(note), isFalse, reason: '«$value» printed Latin');
      expect(note, isNot(contains('NaN')));
      expect(note, contains('از ۱۰'));
    }
  });

  test('a reading that is not a number says so instead of printing NaN', () {
    expect(faDifficultyNote(double.nan), faNoDifficultyNote);
    expect(faDifficultyNote(double.infinity), faNoDifficultyNote);
    expect(hasLatinDigit(faNoDifficultyNote), isFalse);
  });

  test('the card and the memory record print one sentence', () {
    expect(
      strugglingWith(9.6).difficultyNote,
      memory.difficultyNote,
    );
    for (final value in [0.4, 12.7, 9.66666]) {
      expect(
        strugglingWith(value).difficultyNote,
        faDifficultyNote(value),
        reason: 'card disagreed with the shared formatter at $value',
      );
    }
  });

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('the sheet prints the shared sentence at ${scale}x text', (
      tester,
    ) async {
      await pumpSheet(tester, memory: memory, scale: scale);

      expect(tester.takeException(), isNull);
      final texts = printed(tester);
      expect(texts, contains(memory.difficultyNote));
      expect(texts.where((text) => text.contains('سختی مدل')).length, 1);
    });
  }

  testWidgets('the sheet clamps a corrupted reading, never shows it raw', (
    tester,
  ) async {
    await pumpSheet(
      tester,
      memory: const LessonMemory(lapses: 3, difficulty: 12.7),
      scale: 2.0,
    );

    final texts = printed(tester);
    expect(texts, contains(faDifficultyNote(12.7)));
    expect(texts.where((text) => text.contains('۱۲٫۷')), isEmpty);
  });

  testWidgets('a lesson without memory keeps the one no-history sentence', (
    tester,
  ) async {
    await pumpSheet(tester, scale: 2.0);

    final texts = printed(tester);
    expect(texts, contains(noMemoryText));
    expect(texts.where((text) => text.contains('NaN')), isEmpty);
    expect(texts.where((text) => text.contains('سختی مدل')), isEmpty);
  });

  testWidgets('the card prints the same clamped sentence as the formatter', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StrugglingLessonsPanel(
            lessons: [strugglingWith(12.7)],
          ),
        ),
      ),
    );
    await tester.pump();

    final texts = printed(tester);
    expect(texts, contains(faDifficultyNote(12.7)));
    expect(texts.where((text) => text.contains('۱۲٫۷')), isEmpty);
  });
}
