import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/app/app_view_model.dart';
import 'package:study_review_tracker/features/history/widgets/history_tab.dart';

/// Rendered PNGs of the history rows, for judging the review badge by eye.
///
/// The app's own fonts are loaded from the repo, so the images show Vazirmatn
/// rather than the test placeholder glyphs. They are refreshed on demand and
/// skipped in the normal suite, because glyph rasterisation is
/// platform-specific:
///
///   RUN_GOLDENS=1 flutter test --update-goldens test/history_review_tag_golden_test.dart
///
/// The committed `test/goldens/*.png` are the reference images.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;

  setUpAll(() async {
    await _loadFonts('Vazirmatn', const [
      'fonts/Vazirmatn-Regular.ttf',
      'fonts/Vazirmatn-Bold.ttf',
    ]);
    await _loadMaterialIcons();
  });

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final lessons = LessonRepository(appDatabase.db);
    final reviews = ReviewRepository(appDatabase.db);
    final lesson = await lessons.create('شیمی', null, null);
    final lessonId = lesson.lessonId!;
    // Fixed local wall-clock times keep the PNGs byte-stable.
    final now = DateTime(2026, 10, 12, 19);

    Future<ReviewSession> study({
      required int daysAgo,
      required bool flagged,
      String? title,
    }) =>
        reviews.create(
          lessonId,
          now.subtract(Duration(days: daysAgo, hours: 1)),
          now.subtract(Duration(days: daysAgo)),
          countsAsReview: flagged,
          notes: title,
        );

    Future<ReviewSession> complete({
      required int daysAgo,
      required int nextRound,
      required int sourceSessionId,
    }) =>
        reviews.recordCompletion(
          lessonId: lessonId,
          startTime: now.subtract(Duration(days: daysAgo, hours: 1)),
          endTime: now.subtract(Duration(days: daysAgo)),
          durationSeconds: 600,
          nextRound: nextRound,
          sourceSessionId: sourceSessionId,
        );

    // A plain reading, the recorder's queue-ticked reading ("جرم اتمی" - no
    // badge), and two real queue reviews (badge ۱ and ۲).
    await study(daysAgo: 6, flagged: false);
    await study(daysAgo: 4, flagged: true, title: 'جرم اتمی');
    final anchor = await study(daysAgo: 3, flagged: true, title: 'فصل ۲');
    final first = await complete(
      daysAgo: 2,
      nextRound: 2,
      sourceSessionId: anchor.sessionId!,
    );
    await complete(daysAgo: 1, nextRound: 3, sourceSessionId: first.sessionId!);

    viewModel = AppViewModel(
      lessonRepository: lessons,
      reviewRepository: reviews,
    );
    await viewModel.refreshHistory();
  });

  tearDown(() async {
    viewModel.dispose();
    await appDatabase.close();
  });

  Future<void> pumpHistory(
    WidgetTester tester, {
    required Size size,
    required double scale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        locale: const Locale('fa', 'IR'),
        supportedLocales: const [Locale('fa', 'IR')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: HistoryTab(viewModel: viewModel, onMessage: (_) {}),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final scenario in const [
    (name: 'desktop_100', size: Size(1400, 640), scale: 1.0),
    (name: 'desktop_200', size: Size(1400, 980), scale: 2.0),
    (name: 'mobile_100', size: Size(430, 760), scale: 1.0),
    (name: 'mobile_200', size: Size(430, 1100), scale: 2.0),
  ]) {
    testWidgets(
      'history rows with the review badge (${scenario.name})',
      (tester) async {
        await pumpHistory(tester, size: scenario.size, scale: scenario.scale);
        expect(find.text('مرور'), findsNWidgets(2));
        await expectLater(
          find.byType(Scaffold),
          matchesGoldenFile(
            'goldens/history_review_badge_${scenario.name}.png',
          ),
        );
      },
      skip: Platform.environment['RUN_GOLDENS'] != '1',
    );
  }
}

Future<void> _loadFonts(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var loaded = false;
  for (final path in paths) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loader.addFont(
      file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
    );
    loaded = true;
  }
  if (loaded) await loader.load();
}

/// The Material icon font lives in the Flutter SDK, outside the app bundle.
Future<void> _loadMaterialIcons() async {
  var directory = File(Platform.resolvedExecutable).parent;
  for (var depth = 0; depth < 8; depth++) {
    final candidate = File(
      '${directory.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (candidate.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
          candidate.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await loader.load();
      return;
    }
    directory = directory.parent;
  }
}
