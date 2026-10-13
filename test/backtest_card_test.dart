import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/backtest_result.dart';
import 'package:study_review_tracker/widgets/stats/backtest_card.dart';

/// Every string the card renders, so the Persian-digit guarantee can be
/// checked the way the dashboard tests check it.
List<String> visibleText(WidgetTester tester) {
  return [
    for (final widget in tester.widgetList<Text>(find.byType(Text)))
      if (widget.data != null) widget.data!,
  ];
}

bool leaksLatinDigits(List<String> texts) {
  return texts.any((text) => RegExp(r'[0-9]').hasMatch(text));
}

BacktestResult result({
  required double defaultAccuracy,
  required double calibratedAccuracy,
  required double defaultLogLoss,
  required double calibratedLogLoss,
  required double defaultBrier,
  required double calibratedBrier,
  int totalReviews = 24,
}) {
  return BacktestResult(
    totalReviews: totalReviews,
    defaultPredictedCorrect: defaultAccuracy * totalReviews,
    calibratedPredictedCorrect: calibratedAccuracy * totalReviews,
    actualCorrect: 18,
    defaultLogLoss: defaultLogLoss,
    calibratedLogLoss: calibratedLogLoss,
    defaultBrier: defaultBrier,
    calibratedBrier: calibratedBrier,
    windowDays: 30,
  );
}

Future<void> pumpCard(WidgetTester tester, BacktestResult result) async {
  await tester.binding.setSurfaceSize(const Size(1400, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: BacktestCard(result: result)),
    ),
  );
  await tester.pump();
}

void main() {
  group('BacktestCard', () {
    testWidgets('empty state says there is nothing to score', (tester) async {
      await pumpCard(tester, BacktestResult.empty);

      expect(find.text('ارزیابی مدل پیش‌بینی'), findsOneWidget);
      expect(find.text('داده کافی برای ارزیابی نیست'), findsOneWidget);
      expect(find.text('شخصی‌سازی‌شده'), findsNothing);
      expect(find.text('پیش‌فرض'), findsNothing);
    });

    testWidgets('shows both parameter columns and the window badge', (
      tester,
    ) async {
      await pumpCard(
        tester,
        result(
          defaultAccuracy: 0.6,
          calibratedAccuracy: 0.75,
          defaultLogLoss: 0.42,
          calibratedLogLoss: 0.31,
          defaultBrier: 0.24,
          calibratedBrier: 0.19,
        ),
      );

      expect(find.text('شخصی‌سازی‌شده'), findsOneWidget);
      expect(find.text('پیش‌فرض'), findsOneWidget);
      expect(find.text('۲۴ مرور در ۳۰ روز'), findsOneWidget);
      expect(find.text('۶۰٪'), findsOneWidget);
      expect(find.text('۷۵٪'), findsOneWidget);
      // Both decision measures are visible in both columns, so the verdict
      // band can never cite a basis the card refuses to display.
      expect(find.text('خطای لگاریتمی: ۰٫۳۱'), findsOneWidget);
      expect(find.text('خطای لگاریتمی: ۰٫۴۲'), findsOneWidget);
      expect(find.text('خطای مربعی: ۰٫۱۹'), findsOneWidget);
      expect(find.text('خطای مربعی: ۰٫۲۴'), findsOneWidget);
    });

    testWidgets('equal parameter sets declare no measurable difference', (
      tester,
    ) async {
      await pumpCard(
        tester,
        result(
          defaultAccuracy: 0.6,
          calibratedAccuracy: 0.6,
          defaultLogLoss: 0.42,
          calibratedLogLoss: 0.42,
          defaultBrier: 0.24,
          calibratedBrier: 0.24,
        ),
      );

      expect(find.text('تفاوت قابل اندازه‌گیری نیست'), findsOneWidget);
      expect(
        find.text(
          'پارامترهای پیش‌فرض در هر دو خطای نمایش‌داده‌شده بهتر پیش‌بینی می‌کنند',
        ),
        findsNothing,
      );
    });

    testWidgets('calibrated verdict names the displayed penalties', (
      tester,
    ) async {
      await pumpCard(
        tester,
        result(
          defaultAccuracy: 0.6,
          calibratedAccuracy: 0.75,
          defaultLogLoss: 0.42,
          calibratedLogLoss: 0.31,
          defaultBrier: 0.24,
          calibratedBrier: 0.19,
        ),
      );

      expect(
        find.text(
          'مدل شخصی‌سازی‌شده در هر دو خطای نمایش‌داده‌شده بهتر پیش‌بینی می‌کند',
        ),
        findsOneWidget,
      );
      // Even when accuracy improves, the verdict must not quote it - the
      // decision basis is the two penalties, so a case where accuracy
      // regressed yet the penalties won must still read the same message.
      await pumpCard(
        tester,
        result(
          defaultAccuracy: 0.8,
          calibratedAccuracy: 0.6,
          defaultLogLoss: 0.42,
          calibratedLogLoss: 0.31,
          defaultBrier: 0.24,
          calibratedBrier: 0.19,
        ),
      );
      expect(
        find.text(
          'مدل شخصی‌سازی‌شده در هر دو خطای نمایش‌داده‌شده بهتر پیش‌بینی می‌کند',
        ),
        findsOneWidget,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('default verdict says the defaults win for now', (
      tester,
    ) async {
      await pumpCard(
        tester,
        result(
          defaultAccuracy: 0.75,
          calibratedAccuracy: 0.6,
          defaultLogLoss: 0.31,
          calibratedLogLoss: 0.42,
          defaultBrier: 0.19,
          calibratedBrier: 0.24,
        ),
      );

      expect(
        find.text(
          'پارامترهای پیش‌فرض در هر دو خطای نمایش‌داده‌شده بهتر پیش‌بینی می‌کنند',
        ),
        findsOneWidget,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('renders without overflow at 1366 and at 360', (tester) async {
      final card = result(
        defaultAccuracy: 0.6,
        calibratedAccuracy: 0.75,
        defaultLogLoss: 0.42,
        calibratedLogLoss: 0.31,
        defaultBrier: 0.24,
        calibratedBrier: 0.19,
      );

      for (final size in [const Size(1366, 720), const Size(360, 640)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: BacktestCard(result: card))),
        );
        await tester.pump();

        expect(
          tester.takeException(),
          isNull,
          reason: 'overflow at ${size.width}x${size.height}',
        );
      }
      await tester.binding.setSurfaceSize(null);
    });
  });
}
