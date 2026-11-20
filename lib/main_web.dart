import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'data/review_repository.dart';
import 'models/lesson.dart';
import 'models/review_session.dart';
import 'models/statistics.dart';
import 'theme/app_theme.dart';
import 'view_models/active_review_view_model.dart';
import 'widgets/review_tab.dart';

/// A visual harness for the review page, not a second shipping target.
///
/// The desktop entry point owns SQLite, Firebase, the windows plugin and the
/// autosave/recovery boot flow, none of which exist on the web. This entry
/// point deliberately stops one layer earlier: it builds the same
/// [ReviewTab] and the same [ActiveReviewViewModel] against an in-memory
/// repository, with the real theme, Persian locale and Vazirmatn font. It is
/// what `flutter build web -t lib/main_web.dart` renders for visual review;
/// the desktop `lib/main.dart` path and all persisted behaviour are untouched.
void main() {
  runApp(const ReviewWebPreviewApp());
}

class ReviewWebPreviewApp extends StatefulWidget {
  const ReviewWebPreviewApp({super.key});

  @override
  State<ReviewWebPreviewApp> createState() => _ReviewWebPreviewAppState();
}

class _ReviewWebPreviewAppState extends State<ReviewWebPreviewApp> {
  static const _lesson = Lesson(
    lessonId: 1,
    name: 'ریاضی',
    createdAt: '2026-09-07T09:39:00',
  );

  static const _today = PeriodSummary(
    label: 'امروز',
    reviewCount: 1,
    totalSeconds: 10 * 60,
  );

  late final ActiveReviewViewModel _viewModel;
  final _clock = _PreviewClock();

  @override
  void initState() {
    super.initState();
    _viewModel = ActiveReviewViewModel(
      reviewRepository: _MemoryReviewRepository(),
      clock: _clock.call,
    );
    // The goal is a preference; the default 25 minutes is fine for a visual
    // harness, but reading it keeps the browser preview honest about the
    // real control if one is chosen.
    unawaited(_viewModel.loadSessionGoal());
  }

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'پیش‌نمایش وب — ردیاب مرور مطالعه',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.light,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('fa', 'IR')],
      locale: const Locale('fa', 'IR'),
      home: Scaffold(
        body: ReviewTab(
          viewModel: _viewModel,
          selectedLesson: _lesson,
          scheduledReviews: const [],
          onDueReviewSelected: (_) {},
          onDueReviewStarted: (_) {},
          onReviewCompleted: (_) async =>
              (error: null, completedSessionId: null),
          onReviewCompletionUndone: ({
            required completedSessionId,
            required int? sourceSessionId,
          }) async => null,
          reviewIntervalsDays: const [7, 14, 45],
          onReviewIntervalsChanged: (_) async => null,
          dailyGoalMinutes: 30,
          onDailyGoalChanged: (_) async => null,
          overallStats: const OverallStats(
            totalLessons: 1,
            totalReviews: 1,
            totalSeconds: 10 * 60,
            mostReviewed: null,
            perLesson: [],
            today: _today,
            thisWeek: PeriodSummary(
              label: 'این هفته',
              reviewCount: 1,
              totalSeconds: 10 * 60,
            ),
            thisMonth: PeriodSummary(
              label: 'این ماه',
              reviewCount: 1,
              totalSeconds: 10 * 60,
            ),
          ),
          onStopped: () async {},
          onReviewDeleted: (_) async => null,
          onManualEntry: () {},
        ),
      ),
    );
  }
}

/// The real timer uses wall-clock time, so a browser screenshot taken one
/// second after start would show an almost empty goal ruler. This preview
/// clock makes the first read (the session start) six minutes old; every
/// later reading is the real current time. The running page therefore shows
/// a representative 06:00 of a 25-minute goal without faking the widget.
class _PreviewClock {
  bool _started = false;

  DateTime call() {
    if (!_started) {
      _started = true;
      return DateTime.now().subtract(const Duration(minutes: 6));
    }
    return DateTime.now();
  }
}

/// A repository-shaped stand-in: `ActiveReviewViewModel` only needs `create`
/// for the visual flow, and no desktop database is opened on web.
class _MemoryReviewRepository extends ReviewRepository {
  _MemoryReviewRepository() : super(const _UnusedPreviewDatabase());

  int _nextId = 1;

  @override
  Future<ReviewSession> create(
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    Duration? activeDuration,
    bool countsAsReview = false,
    int? quality,
    int? reviewRound,
    String? notes,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final duration =
        activeDuration?.inSeconds ?? endTime.difference(startTime).inSeconds;
    final id = _nextId++;
    return ReviewSession(
      sessionId: id,
      syncId: 'web-preview-$id',
      lessonId: lessonId,
      startTime: startTime.toUtc().toIso8601String(),
      endTime: endTime.toUtc().toIso8601String(),
      durationSeconds: duration,
      countsAsReview: countsAsReview,
      quality: quality,
      reviewRound: reviewRound,
      notes: notes,
      createdAt: now,
      updatedAt: now,
    );
  }
}

/// The repository's constructor requires a `Database`, but this entry point
/// never reads or writes one. Any accidental query fails loudly instead of
/// silently reaching for a desktop plugin on web.
class _UnusedPreviewDatabase implements Database {
  const _UnusedPreviewDatabase();

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('The web visual preview has no database.');
}
