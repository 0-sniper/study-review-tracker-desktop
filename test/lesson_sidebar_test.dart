import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/lessons/widgets/lesson_sidebar.dart';

void main() {
  const lessons = [
    Lesson(lessonId: 1, name: 'زیست‌شناسی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'ریاضی', createdAt: '2026-01-01T00:00:00Z'),
  ];

  Future<void> pumpSidebar(
    WidgetTester tester, {
    required bool selectionActive,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 600,
            child: LessonSidebar(
              lessons: lessons,
              statsByLessonId: const {},
              selectedLessonId: 1,
              selectionActive: selectionActive,
              enabled: true,
              onSelect: (_) {},
              onAdd: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The decorated box behind a row - the thing that carries the tint and the
  /// 4px start border.
  AnimatedContainer rowOf(WidgetTester tester, String name) {
    return tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.text(name),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
  }

  BorderDirectional borderOf(AnimatedContainer row) =>
      (row.decoration! as BoxDecoration).border! as BorderDirectional;

  testWidgets('an active selection tints the picked row and colours its name', (
    tester,
  ) async {
    await pumpSidebar(tester, selectionActive: true);

    final accent = lessonColor(1);
    final row = rowOf(tester, 'زیست‌شناسی');
    final decoration = row.decoration! as BoxDecoration;
    expect(decoration.color, accent.withValues(alpha: 0.15));
    expect(borderOf(row).start.color, accent);
    expect(borderOf(row).start.width, 4);
    // The picked name wears its lesson colour; a plain row keeps the theme's
    // own text colour (a concrete value from the text theme, not null).
    final plain = tester.widget<Text>(find.text('ریاضی')).style?.color;
    expect(
      tester.widget<Text>(find.text('زیست‌شناسی')).style?.color,
      accent,
    );
    expect(plain, isNot(accent));

    // The row that is not picked says nothing.
    final other = rowOf(tester, 'ریاضی');
    expect((other.decoration! as BoxDecoration).color, Colors.transparent);
    expect(borderOf(other).start.color, Colors.transparent);
  });

  testWidgets('an inactive selection leaves every row neutral', (
    tester,
  ) async {
    // On the statistics page the chosen lesson changes nothing, so a tinted
    // row would promise a scope the page does not honour.
    await pumpSidebar(tester, selectionActive: false);

    final neutral = tester.widget<Text>(find.text('ریاضی')).style?.color;
    for (final name in ['زیست‌شناسی', 'ریاضی']) {
      final row = rowOf(tester, name);
      expect(
        (row.decoration! as BoxDecoration).color,
        Colors.transparent,
        reason: name,
      );
      expect(borderOf(row).start.color, Colors.transparent, reason: name);
      // Both names look alike: the picked one keeps no accent of its own.
      expect(
        tester.widget<Text>(find.text(name)).style?.color,
        neutral,
        reason: name,
      );
    }
  });

  testWidgets('the hint still explains where the selection applies', (
    tester,
  ) async {
    await pumpSidebar(tester, selectionActive: false);

    expect(
      find.text(
        'انتخاب درس فقط روی صفحهٔ مرور اثر دارد؛ آمار برای همهٔ درس‌هاست.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
