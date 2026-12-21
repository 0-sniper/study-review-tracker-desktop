import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/features/review/models/daily_plan.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/shared/widgets/common/chart_chip.dart';
import 'package:study_review_tracker/features/statistics/widgets/stats_type.dart';
import 'package:study_review_tracker/features/statistics/widgets/weekly_bars_chart.dart';

/// The accessibility acceptance criteria for this UI, asserted where a test
/// can see them: the text floors, the ban on decorative separators, a visible
/// keyboard focus colour and a textual summary for a chart.
///
/// The source scans read `lib/` from the project root, which is the working
/// directory of `flutter test`. They are the mechanical half of the same audit
/// a reviewer would do by grepping - a new 10px caption or a re-introduced
/// middle dot fails the suite instead of shipping.
Iterable<File> _libSources() sync* {
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('.dart')) yield entity;
  }
}

void main() {
  group('text floors', () {
    test('no literal font size in lib is below the 12sp secondary floor', () {
      final pattern = RegExp(r'fontSize:\s*([0-9]+(?:\.[0-9]+)?)');
      final violations = <String>[];
      for (final file in _libSources()) {
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final match = pattern.firstMatch(lines[i]);
          if (match == null) continue;
          final size = double.parse(match.group(1)!);
          if (size < 12) {
            violations.add('${file.path}:${i + 1}: ${lines[i].trim()}');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('the forecast painter draws its labels at the 12sp floor', () {
      final source =
          File('lib/features/statistics/widgets/forecast_fan_chart.dart')
              .readAsStringSync();
      // The chart paints into a canvas, so its sizes are `size:` arguments to
      // the text helper rather than TextStyle.fontSize.
      expect(
        RegExp(r'\bsize:\s*(1[01]|[0-9])\b').hasMatch(source),
        isFalse,
        reason: 'a canvas label was painted below 12sp',
      );
    });

    test('the theme floors every text role, body at 14sp', () {
      for (final brightness in Brightness.values) {
        final theme = buildAppTheme(brightness: brightness);
        final text = theme.textTheme;
        double sizeOf(TextStyle? style) => style?.fontSize ?? 0;

        expect(
          sizeOf(text.bodyLarge),
          greaterThanOrEqualTo(14),
          reason: '$brightness bodyLarge',
        );
        expect(
          sizeOf(text.bodyMedium),
          greaterThanOrEqualTo(14),
          reason: '$brightness bodyMedium',
        );
        expect(
          sizeOf(text.bodySmall),
          greaterThanOrEqualTo(12),
          reason: '$brightness bodySmall',
        );
        expect(
          sizeOf(text.labelLarge),
          greaterThanOrEqualTo(14),
          reason: '$brightness labelLarge',
        );
        expect(
          sizeOf(text.labelMedium),
          greaterThanOrEqualTo(12),
          reason: '$brightness labelMedium',
        );
        expect(
          sizeOf(text.labelSmall),
          greaterThanOrEqualTo(12),
          reason: '$brightness labelSmall - Material defaults this to 11',
        );
      }
    });

    test('no painter helper defaults its text below 12sp', () {
      // The radar's `_label` defaulted to 11, which no `fontSize:` grep can
      // see: the size lived in the parameter list.
      final pattern = RegExp(r'double\s+size\s*=\s*([0-9]+(?:\.[0-9]+)?)');
      final violations = <String>[];
      for (final file in _libSources()) {
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final match = pattern.firstMatch(lines[i]);
          if (match == null) continue;
          if (double.parse(match.group(1)!) < 12) {
            violations.add('${file.path}:${i + 1}: ${lines[i].trim()}');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('the statistics page scale keeps a 12sp micro floor', () {
      expect(StatsType.sizeMicro, greaterThanOrEqualTo(12));
      expect(StatsType.sizeLabel, greaterThanOrEqualTo(14));
    });
  });

  group('no decorative separators', () {
    test('lib contains no middle dot or bullet glyph at all', () {
      final offenders = <String>[];
      for (final file in _libSources()) {
        final text = file.readAsStringSync();
        if (text.contains('·') || text.contains('•')) offenders.add(file.path);
      }
      expect(offenders, isEmpty, reason: offenders.join(', '));
    });

    test('a personalised difficulty note is parenthesised, not dotted', () {
      final note = faDifficultyNote(9.6, personalized: true);
      expect(note, isNot(contains('·')));
      expect(note, contains('(مدل شخصی)'));
      expect(note, startsWith('سختی مدل برای این درس'));
      expect(faDifficultyNote(9.6), isNot(contains('مدل شخصی')));
    });

    test('inline joins use a comma, not a divider glyph', () {
      final joined = faInlineJoin(['الف', 'ب']);
      expect(joined, contains('الف، ب'));
      expect(joined, isNot(contains('·')));
      expect(
        faStudySummary(totalSeconds: 786, reviewCount: 2),
        isNot(contains('·')),
      );
    });

    test('the plan headline no longer separates its two facts with a dot', () {
      final plan = DailyPlan(
        items: [
          DailyPlanItem(
            lessonId: 1,
            lessonName: 'زیست‌شناسی',
            dueAt: DateTime(2026, 11, 17),
            isOverdue: false,
            reason: 'امروز سررسید',
            estimatedMinutes: 15,
          ),
        ],
        totalMinutes: 45,
        tone: DailyPlanTone.normal,
      );
      expect(plan.headline, isNot(contains('·')));
      expect(plan.headline, contains('مرور'));
      expect(plan.headline, contains('۴۵ دقیقه'));
    });

    test('no visible string joins text with a bar, dash or dot', () {
      // The old audit looked only for `·` and `•`. A joiner is any of them,
      // spaced on both sides or handed to join(): this reads every
      // non-comment line of lib and reports the quoted fragments.
      const banned = ['·', '•', '|', '—', '–', '­', '¦'];
      final offenders = <String>[];
      for (final file in _libSources()) {
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trimLeft().startsWith('//')) continue;
          final hit = banned.any(
            (glyph) =>
                line.contains(' $glyph ') ||
                line.contains("join('$glyph") ||
                line.contains("join(' $glyph") ||
                ((glyph == '·' || glyph == '•') && line.contains(glyph)),
          );
          if (hit ||
              line.contains('·') ||
              line.contains('•') ||
              line.contains('­') ||
              line.contains('¦')) {
            offenders.add('${file.path}:${i + 1}: ${line.trim()}');
          }
        }
      }
      expect(offenders, isEmpty, reason: offenders.join('\n'));
    });

    test('a time range reads as a word, not a dash join', () {
      final start = DateTime(2026, 9, 7, 8, 48);
      final end = DateTime(2026, 9, 7, 9, 39);
      expect(faTimeRange(start, end), contains('تا'));
      expect(faTimeRange(start, end), isNot(contains('–')));
    });

    test('every chart exposes a numeric semantics summary', () {
      const charts = {
        'lib/features/statistics/widgets/lesson_radar_chart.dart':
            'label: summary',
        'lib/features/statistics/widgets/weekly_bars_chart.dart':
            'label: summary',
        'lib/features/statistics/widgets/monthly_bars_chart.dart':
            'label: summary',
        'lib/features/statistics/widgets/hourly_bars_chart.dart':
            'label: summary',
        'lib/features/statistics/widgets/forecast_fan_chart.dart':
            'label: summary',
        'lib/features/statistics/widgets/activity_heatmap.dart':
            "label: 'فعالیت",
      };
      for (final entry in charts.entries) {
        final source = File(entry.key).readAsStringSync();
        expect(source, contains('Semantics('), reason: entry.key);
        expect(source, contains(entry.value), reason: entry.key);
        expect(RegExp(r'faNum\(').hasMatch(source), isTrue, reason: entry.key);
      }
    });
  });

  group('focus', () {
    test('no control is a bare GestureDetector', () {
      for (final file in _libSources()) {
        final code = file
            .readAsLinesSync()
            .where((line) => !line.trimLeft().startsWith('//'))
            .join('\n');
        expect(
          code,
          isNot(contains('GestureDetector(')),
          reason: '${file.path} uses a pointer-only control',
        );
      }
    });

    test('the theme focus colour is a visible overlay on both themes', () {
      for (final brightness in Brightness.values) {
        final theme = buildAppTheme(brightness: brightness);
        expect(
          theme.focusColor.a,
          greaterThanOrEqualTo(0.2),
          reason: '$brightness focus overlay',
        );
        expect(theme.focusColor, isNot(theme.colorScheme.surface));
      }
    });

    testWidgets('a chart chip is reachable with Tab and owns the focus', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Center(
              child: ChartChip(
                label: 'امروز',
                selected: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      final focus = FocusManager.instance.primaryFocus;
      expect(focus, isNotNull);
      expect(
        focus!.context?.findAncestorWidgetOfExactType<InkWell>(),
        isNotNull,
        reason: 'Tab must land on the chip button, not on a dead node',
      );
    });
  });

  group('chart summaries', () {
    testWidgets('the week chart speaks its total to the accessibility tree', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(
            body: WeeklyBarsChart(dailyMinutes: [10, 20, 30]),
          ),
        ),
      );

      expect(
        find.bySemanticsLabel(RegExp('مجموع ۶۰ دقیقه')),
        findsOneWidget,
      );
      handle.dispose();
    });
  });
}
