import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/app/app_view_model.dart';
import 'package:study_review_tracker/features/history/widgets/history_tab.dart';

/// The session editor's three duration boxes have to read what a Persian
/// keyboard actually produces. They used to call `int.tryParse` on the raw
/// text, so «۱۲» was rejected with the "invalid duration" message even though
/// the app itself prints every number it owns in those digits. Persian
/// (۰-۹) and Arabic-Indic (٠-٩) digits now mean the same as Latin ones, and
/// an out-of-range or non-numeric entry keeps the existing message instead of
/// becoming zero.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late _RecordingViewModel viewModel;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final lessons = LessonRepository(appDatabase.db);
    final reviews = ReviewRepository(appDatabase.db);
    final lesson = await lessons.create('ریاضی', null, null);
    final now = DateTime(2026, 10, 12, 19);
    await reviews.create(
      lesson.lessonId!,
      now.subtract(const Duration(hours: 1)),
      now,
      notes: 'فصل ۲',
    );
    viewModel = _RecordingViewModel(
      lessonRepository: lessons,
      reviewRepository: reviews,
    );
    viewModel.lessons = [lesson];
    await viewModel.refreshHistory();
  });

  tearDown(() async {
    viewModel.dispose();
    await appDatabase.close();
  });

  Future<void> openEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HistoryTab(viewModel: viewModel, onMessage: (_) {}),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('ویرایش مرور'));
    await tester.pumpAndSettle();
    expect(find.text('ویرایش مرور'), findsOneWidget);
  }

  Future<void> enterDuration(
    WidgetTester tester, {
    required String hours,
    required String minutes,
    required String seconds,
  }) async {
    await tester.enterText(find.widgetWithText(TextField, 'ساعت'), hours);
    await tester.enterText(find.widgetWithText(TextField, 'دقیقه'), minutes);
    await tester.enterText(find.widgetWithText(TextField, 'ثانیه'), seconds);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('ذخیره'));
    await tester.pumpAndSettle();
  }

  const invalidMessage =
      'مدت باید عدد معتبر و حداقل ۵ ثانیه باشد. دقیقه و ثانیه باید بین ۰ تا ۵۹ باشند.';

  testWidgets('Persian digits in the duration boxes are the same numbers', (
    tester,
  ) async {
    await openEditor(tester);
    await enterDuration(tester, hours: '۱۲', minutes: '۳۴', seconds: '۵۶');
    await save(tester);

    expect(find.text(invalidMessage), findsNothing);
    expect(find.text('ویرایش مرور'), findsNothing);
    expect(viewModel.savedSeconds, 12 * 3600 + 34 * 60 + 56);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic-Indic digits are read the same way', (tester) async {
    await openEditor(tester);
    await enterDuration(tester, hours: '١٢', minutes: '٣٤', seconds: '٥٦');
    await save(tester);

    expect(find.text(invalidMessage), findsNothing);
    expect(find.text('ویرایش مرور'), findsNothing);
    expect(viewModel.savedSeconds, 12 * 3600 + 34 * 60 + 56);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a Persian minute over 59 keeps the existing message', (
    tester,
  ) async {
    await openEditor(tester);
    await enterDuration(tester, hours: '۰', minutes: '۷۵', seconds: '۰');
    await save(tester);

    expect(viewModel.savedSeconds, isNull);
    expect(find.text(invalidMessage), findsOneWidget);
    expect(find.text('ویرایش مرور'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a non-digit character is refused, not read as zero', (
    tester,
  ) async {
    await openEditor(tester);
    await enterDuration(tester, hours: '۰', minutes: 'الف', seconds: '۰');
    await save(tester);

    expect(viewModel.savedSeconds, isNull);
    expect(find.text(invalidMessage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// Records what the editor hands to the view model, so the test can read the
/// parsed duration without writing to the database in a widget-test body.
class _RecordingViewModel extends AppViewModel {
  _RecordingViewModel({
    required super.lessonRepository,
    required super.reviewRepository,
  });

  int? savedSeconds;

  @override
  Future<String?> updateReviewSession(
    int sessionId,
    int lessonId,
    DateTime start,
    DateTime end, {
    required int durationSeconds,
    String? title,
    bool? countsAsReview,
  }) async {
    savedSeconds = durationSeconds;
    return null;
  }
}
