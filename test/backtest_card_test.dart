import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/fsrs_optimizer.dart';
import 'package:study_review_tracker/features/statistics/widgets/backtest_card.dart';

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
  int informativeEvents = 120,
  int trainEvents = 104,
  int gradedEvents = 128,
  int holdoutEvents = 16,
  int holdoutLapses = 2,
  double defaultLogLoss = 0.42,
  double calibratedLogLoss = 0.31,
  double defaultBrier = 0.24,
  double calibratedBrier = 0.19,
  double? attemptedLogLoss,
  double? attemptedBrier,
  CalibrationBlocker blocker = CalibrationBlocker.none,
  double requiredRelativeImprovement = 0.02,
  List<CalibrationBin>? reliability,
}) {
  final curve = reliability ??
      (holdoutEvents == 0
          ? const <CalibrationBin>[]
          : CalibrationBin.curve([
              for (var i = 0; i < holdoutEvents - 4; i++)
                (predicted: 0.2, recalled: i < 3),
              for (var i = 0; i < 4; i++) (predicted: 0.8, recalled: true),
            ]));
  return FsrsCalibration(
    parameters: FSRSParameters.defaultParams(),
    personalized: personalized,
    reason: 'test',
    informativeEvents: informativeEvents,
    trainEvents: trainEvents,
    holdoutEvents: holdoutEvents,
    holdoutLapses: holdoutLapses,
    fittedParameters: 2,
    defaultHoldoutLogLoss: defaultLogLoss,
    calibratedHoldoutLogLoss: calibratedLogLoss,
    defaultHoldoutBrier: defaultBrier,
    calibratedHoldoutBrier: calibratedBrier,
    attemptedHoldoutLogLoss: attemptedLogLoss,
    attemptedHoldoutBrier: attemptedBrier,
    blocker: blocker,
    requiredRelativeImprovement: requiredRelativeImprovement,
    gradedEvents: gradedEvents,
    reliability: curve,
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
      expect(find.text('۱۶ مرور اخیر'), findsOneWidget);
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
          'قضاوت روی ۱۶ مرور اخیر که فیت آن‌ها را ندیده است (شامل ۲ فراموشی).',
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
          'قضاوت روی ۱۶ مرور اخیر که فیت آن‌ها را ندیده است (شامل ۲ فراموشی).',
        ),
        findsOneWidget,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('below the floor the card counts the reviews still missing', (
      tester,
    ) async {
      await pumpCard(
        tester,
        calibration(
          personalized: false,
          informativeEvents: 23,
          trainEvents: 0,
          gradedEvents: 60,
          holdoutEvents: 0,
          holdoutLapses: 0,
        ),
      );

      expect(find.text('۲۳ از ۴۸ مرور لازم'), findsOneWidget);
      expect(find.text('۲۵ مرور مؤثر دیگر تا شخصی‌سازی'), findsOneWidget);
      expect(
        find.text('۲۳ مرور از ۶۰ مرور نمره‌دار قابل خواندن است.'),
        findsOneWidget,
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, closeTo(23 / 48, 1e-9));
      expect(find.text('شخصی‌سازی‌شده'), findsNothing);
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('a holdout-mix refusal says what the window actually held', (
      tester,
    ) async {
      await pumpCard(
        tester,
        calibration(
          personalized: false,
          informativeEvents: 48,
          gradedEvents: 49,
          holdoutEvents: 29,
          holdoutLapses: 0,
          blocker: CalibrationBlocker.holdoutMix,
        ),
      );

      expect(
        find.text('مرور کافی هست، اما پنجرهٔ اخیر برای سنجش کافی نیست'),
        findsOneWidget,
      );
      expect(
        find.text(
          'برای سنجش، پنجرهٔ اخیر باید دست‌کم ۲ فراموشی و ۶ یادآوری داشته '
          'باشد (اکنون ۰ فراموشی و ۲۹ یادآوری).',
        ),
        findsOneWidget,
      );
      expect(
        find.text('یک پنجرهٔ همه‌یادآوری برای هیچ پارامتری قابل سنجش نیست.'),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        find.text('۴۸ مرور از ۴۹ مرور نمره‌دار قابل خواندن است.'),
        findsOneWidget,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('a too-thin training window gets its own refusal copy', (
      tester,
    ) async {
      await pumpCard(
        tester,
        calibration(
          personalized: false,
          informativeEvents: 48,
          gradedEvents: 52,
          holdoutEvents: 0,
          holdoutLapses: 0,
          blocker: CalibrationBlocker.tierTooThin,
        ),
      );

      expect(find.text('مرورهای آموزشی برای فیت کافی نیست'), findsOneWidget);
      expect(
        find.textContaining('برای جست‌وجوی پارامترها چیز کافی نمانده است'),
        findsOneWidget,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets(
        'a refused fit shows its attempted scores, not the fallback '
        'twice', (tester) async {
      await pumpCard(
        tester,
        calibration(
          personalized: false,
          defaultLogLoss: 0.40,
          calibratedLogLoss: 0.40,
          defaultBrier: 0.24,
          calibratedBrier: 0.24,
          attemptedLogLoss: 0.46,
          attemptedBrier: 0.27,
          blocker: CalibrationBlocker.notImproved,
        ),
      );

      // The deployed model's column stays the defaults; the refused attempt
      // keeps its own real numbers under the honest label instead of being
      // overwritten by the fallback it lost to.
      expect(find.text('فیت‌شده'), findsOneWidget);
      expect(find.text('پیش‌فرض'), findsOneWidget);
      expect(find.text('خطای لگاریتمی: ۰٫۴۶'), findsOneWidget);
      expect(find.text('خطای لگاریتمی: ۰٫۴۰'), findsOneWidget);
      expect(find.text('خطای مربعی: ۰٫۲۷'), findsOneWidget);
      expect(find.text('خطای مربعی: ۰٫۲۴'), findsOneWidget);
      expect(
        find.text(
          'فیت پیشنهادی به مرز ۲٪ نرسید؛ پارامترهای پیش‌فرض ماندند',
        ),
        findsOneWidget,
      );
      // The "confirmed defaults" claim would be false for a scored attempt
      // that lost; only the fallback-won copy may fire.
      expect(
        find.text('پارامترهای پیش‌فرض روی مرورهای کنارگذاشته‌شده تأیید شدند'),
        findsNothing,
      );
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('the results state prints coverage and calibration error', (
      tester,
    ) async {
      final reliability = CalibrationBin.curve([
        for (var i = 0; i < 12; i++) (predicted: 0.2, recalled: i < 3),
        for (var i = 0; i < 4; i++) (predicted: 0.8, recalled: true),
      ]);
      await pumpCard(
        tester,
        calibration(
          personalized: true,
          informativeEvents: 85,
          gradedEvents: 100,
          reliability: reliability,
        ),
      );

      expect(find.text('پوشش: ۸۵٪ از ۱۰۰ مرور نمره‌دار'), findsOneWidget);
      // ECE = 0.75 * |0.25 - 0.20| + 0.25 * |1.00 - 0.80| = 8.75% -> 9%.
      expect(find.text('خطای کالیبراسیون: ۹٪'), findsOneWidget);
      expect(find.text('نمودار اعتماد'), findsOneWidget);
      expect(find.text('خط مورب، کالیبراسیون کامل است.'), findsOneWidget);
      expect(leaksLatinDigits(visibleText(tester)), isFalse);
    });

    testWidgets('the reliability curve is announced as one chart', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpCard(tester, calibration(personalized: true));

      expect(find.bySemanticsLabel('نمودار اعتماد مدل'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the ECE warning fires under sixteen held-out reviews', (
      tester,
    ) async {
      await pumpCard(
        tester,
        calibration(personalized: true, holdoutEvents: 15),
      );
      expect(find.textContaining('شاهد کم'), findsOneWidget);

      await pumpCard(
        tester,
        calibration(personalized: true, holdoutEvents: 16),
      );
      expect(find.textContaining('شاهد کم'), findsNothing);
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
