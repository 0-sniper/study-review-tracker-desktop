import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/services/fsrs.dart';
import 'package:study_review_tracker/services/fsrs_optimizer.dart';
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

/// A calibration whose held-out window the fit never trained on.
FsrsCalibration calibration({
  required bool personalized,
  int holdoutEvents = 6,
  int holdoutLapses = 2,
  double defaultLogLoss = 0.42,
  double calibratedLogLoss = 0.31,
  double defaultBrier = 0.24,
  double calibratedBrier = 0.19,
}) {
  return FsrsCalibration(
    parameters: FSRSParameters.defaultParams(),
    personalized: personalized,
    reason: 'test',
    informativeEvents: 18,
    trainEvents: 12,
    holdoutEvents: holdoutEvents,
    holdoutLapses: holdoutLapses,
    fittedParameters: 2,
    defaultHoldoutLogLoss: defaultLogLoss,
    calibratedHoldoutLogLoss: calibratedLogLoss,
    defaultHoldoutBrier: defaultBrier,
    calibratedHoldoutBrier: calibratedBrier,
  );
}

Future<void> pumpCard(WidgetTester tester, FsrsCalibration? calibration) async {
  await tester.binding.setSurfaceSize(const Size(1400, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: BacktestCard(calibration: calibration)),
    ),
  );
  await tester.pump();
}

void main() {
  group('BacktestCard', () {
    testWidgets('null calibration shows the empty state', (tester) async {
      await pumpCard(tester, null);

      expect(find.text('ارزیابی مدل پیش‌بینی'), findsOneWidget);
      expect(find.text('داده کافی برای ارزیابی نیست'), findsOneWidget);
      expect(find.text('شخصی‌سازی‌شده'), findsNothing);
      expect(find.text('پیش‌فرض'), findsNothing);
    });

    testWidgets('rejected fit says there is not enough data yet', (
      tester,
    ) async {
      await pumpCard(
        tester,
        calibration(personalized: false, holdoutEvents: 0, holdoutLapses: 0),
      );

      expect(find.text('ارزیابی مدل پیش‌بینی'), findsOneWidget);
      expect(
        find.text('هنوز دادهٔ کافی برای شخصی‌سازی نیست'),
        findsOneWidget,
      );
      expect(find.text('شخصی‌سازی‌شده'), findsNothing);
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('shows both holdout columns and the window badge', (
      tester,
    ) async {
      await pumpCard(tester, calibration(personalized: true));

      expect(find.text('شخصی‌سازی‌شده'), findsOneWidget);
      expect(find.text('پیش‌فرض'), findsOneWidget);
      expect(find.text('۶ مرور اخیر'), findsOneWidget);
      expect(find.text('خطای لگاریتمی: ۰٫۳۱'), findsOneWidget);
      expect(find.text('خطای لگاریتمی: ۰٫۴۲'), findsOneWidget);
      expect(find.text('خطای مربعی: ۰٫۱۹'), findsOneWidget);
      expect(find.text('خطای مربعی: ۰٫۲۴'), findsOneWidget);
    });

    testWidgets('a marginal accepted fit reads not measurable, not a win',
        (tester) async {
      // The numbers measured on the user's real database: the fit beat the
      // defaults by ~0.2% log-loss and ~0.7% Brier on the held-out window -
      // real but inside the significance threshold, so nothing may be
      // claimed.
      await pumpCard(
        tester,
        calibration(
          personalized: true,
          defaultLogLoss: 3.5586,
          calibratedLogLoss: 3.5521,
          defaultBrier: 0.1597,
          calibratedBrier: 0.1586,
        ),
      );

      expect(find.text('تفاوت قابل اندازه‌گیری نیست'), findsOneWidget);
      // The card between the two extremes: neither message may fire.
      expect(
        find.textContaining(
          'مدل شخصی‌سازی‌شده',
        ),
        findsNothing,
      );
      expect(
        find.text('پارامترهای پیش‌فرض روی مرورهای کنارگذاشته‌شده تأیید شدند'),
        findsNothing,
      );
      // The columns still print - a honest card shows evidence, not a
      // verdict only.
      expect(find.textContaining('خطای لگاریتمی'), findsNWidgets(2));
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('personalized verdict names both displayed penalties', (
      tester,
    ) async {
      await pumpCard(tester, calibration(personalized: true));

      // log-loss: (0.42 - 0.31) / 0.42 = 26%. Brier: (0.24 - 0.19) / 0.24 = 21%.
      expect(
        find.text(
          'مدل شخصی‌سازی‌شده خطای لگاریتمی را ۲۶٪ و خطای مربعی را ۲۱٪ کم کرد',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'قضاوت روی ۶ مرور اخیر که فیت آن‌ها را ندیده است (شامل ۲ فراموشی).',
        ),
        findsOneWidget,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('confirmed defaults say so without claiming a fit', (
      tester,
    ) async {
      await pumpCard(
        tester,
        calibration(
          personalized: false,
          defaultLogLoss: 0.31,
          calibratedLogLoss: 0.31,
          defaultBrier: 0.19,
          calibratedBrier: 0.19,
        ),
      );

      expect(
        find.text('پارامترهای پیش‌فرض روی مرورهای کنارگذاشته‌شده تأیید شدند'),
        findsOneWidget,
      );
      expect(
        find.text(
          'قضاوت روی ۶ مرور اخیر که فیت آن‌ها را ندیده است (شامل ۲ فراموشی).',
        ),
        findsOneWidget,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('renders without overflow at 1366 and at 360', (tester) async {
      final card = calibration(personalized: true);

      for (final size in [const Size(1366, 720), const Size(360, 640)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: BacktestCard(calibration: card))),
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
