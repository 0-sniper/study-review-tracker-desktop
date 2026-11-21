import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'core/layout/app_breakpoints.dart';
import 'data/review_repository.dart';
import 'models/lesson.dart';
import 'models/review_session.dart';
import 'models/statistics.dart';
import 'theme/app_theme.dart';
import 'view_models/active_review_view_model.dart';
import 'widgets/lesson_sidebar.dart';
import 'widgets/review_tab.dart';

/// A visual harness for the desktop shell's review page and lesson menu, not
/// a second shipping target.
///
/// The desktop entry point owns SQLite, Firebase, the windows plugin and the
/// autosave/recovery boot flow, none of which exist on the web. This entry
/// point deliberately stops one layer earlier: it builds the same
/// [ReviewTab], [LessonSidebar] and [ActiveReviewViewModel] against in-memory
/// data, with the real theme, Persian locale and Vazirmatn font. It is what
/// `flutter build web -t lib/main_web.dart` renders for visual review; the
/// desktop `lib/main.dart` path and all persisted behaviour are untouched.
void main() {
  runApp(const ReviewWebPreviewApp());
}

class ReviewWebPreviewApp extends StatefulWidget {
  const ReviewWebPreviewApp({super.key});

  @override
  State<ReviewWebPreviewApp> createState() => _ReviewWebPreviewAppState();
}

class _ReviewWebPreviewAppState extends State<ReviewWebPreviewApp> {
  static const _lessons = [
    Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-09-07T09:39:00'),
    Lesson(lessonId: 2, name: 'زیست‌شناسی', createdAt: '2026-09-07T09:39:00'),
    Lesson(lessonId: 3, name: 'فیزیک', createdAt: '2026-09-07T09:39:00'),
    Lesson(lessonId: 4, name: 'ادبیات', createdAt: '2026-09-07T09:39:00'),
    Lesson(lessonId: 5, name: 'شیمی', createdAt: '2026-09-07T09:39:00'),
    Lesson(lessonId: 6, name: 'برنامه‌نویسی', createdAt: '2026-09-07T09:39:00'),
  ];

  static const _statsByLessonId = {
    1: LessonStats(
      lessonId: 1,
      name: 'ریاضی',
      reviewCount: 94,
      totalSeconds: 66360,
      averageSeconds: 706,
      lastReviewed: null,
    ),
    2: LessonStats(
      lessonId: 2,
      name: 'زیست‌شناسی',
      reviewCount: 61,
      totalSeconds: 34800,
      averageSeconds: 570,
      lastReviewed: null,
    ),
    3: LessonStats(
      lessonId: 3,
      name: 'فیزیک',
      reviewCount: 48,
      totalSeconds: 26100,
      averageSeconds: 544,
      lastReviewed: null,
    ),
    4: LessonStats(
      lessonId: 4,
      name: 'ادبیات',
      reviewCount: 32,
      totalSeconds: 17520,
      averageSeconds: 548,
      lastReviewed: null,
    ),
    5: LessonStats(
      lessonId: 5,
      name: 'شیمی',
      reviewCount: 27,
      totalSeconds: 12600,
      averageSeconds: 467,
      lastReviewed: null,
    ),
    6: LessonStats(
      lessonId: 6,
      name: 'برنامه‌نویسی',
      reviewCount: 18,
      totalSeconds: 7500,
      averageSeconds: 417,
      lastReviewed: null,
    ),
  };

  int _selectedLessonId = 1;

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
    final selectedLesson = _lessons.firstWhere(
      (lesson) => lesson.lessonId == _selectedLessonId,
      orElse: () => _lessons.first,
    );
    // A width override through `?w=420` renders the narrow shell in the same
    // browser tab, which is how the drawer is reviewed without resizing the
    // browser panel.
    final previewWidth = double.tryParse(Uri.base.queryParameters['w'] ?? '');
    return MaterialApp(
      title: 'پیش‌نمایش وب — ردیاب مرور مطالعه',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.light,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('fa', 'IR')],
      locale: const Locale('fa', 'IR'),
      home: _PreviewShell(
        previewWidth: previewWidth,
        review: ReviewTab(
          viewModel: _viewModel,
          selectedLesson: selectedLesson,
          scheduledReviews: const [],
          onDueReviewSelected: (id) => setState(() => _selectedLessonId = id),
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
            totalLessons: 6,
            totalReviews: 280,
            totalSeconds: 164880,
            mostReviewed: null,
            perLesson: [],
            today: _today,
            thisWeek: PeriodSummary(
              label: 'این هفته',
              reviewCount: 12,
              totalSeconds: 90 * 60,
            ),
            thisMonth: PeriodSummary(
              label: 'این ماه',
              reviewCount: 48,
              totalSeconds: 6 * 3600,
            ),
          ),
          onStopped: () async {},
          onReviewDeleted: (_) async => null,
          onManualEntry: () {},
        ),
        menu: LessonSidebar(
          lessons: _lessons,
          statsByLessonId: _statsByLessonId,
          selectedLessonId: _selectedLessonId,
          enabled: true,
          onSelect: (id) => setState(() => _selectedLessonId = id),
          onAdd: () {},
        ),
      ),
    );
  }
}

/// The same two arrangements the desktop shell uses: below
/// [AppBreakpoints.narrow] the menu is a Drawer and the page is the whole
/// body; above it the menu is a persistent column at the left edge.
class _PreviewShell extends StatelessWidget {
  const _PreviewShell({
    required this.previewWidth,
    required this.review,
    required this.menu,
  });

  final double? previewWidth;
  final Widget review;
  final Widget menu;

  @override
  Widget build(BuildContext context) {
    final width = previewWidth;
    if (width == null) return _shell(context);
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: SizedBox(
          width: width,
          height: double.infinity,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(size: Size(width, MediaQuery.sizeOf(context).height)),
            child: _shell(context),
          ),
        ),
      ),
    );
  }

  Widget _shell(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < AppBreakpoints.narrow) {
          return Scaffold(
            appBar: AppBar(title: const Text('ردیاب مرور مطالعه')),
            drawer: Drawer(child: SafeArea(child: menu)),
            body: review,
          );
        }
        final colors = Theme.of(context).colorScheme;
        return Scaffold(
          body: Row(
            children: [
              Expanded(child: review),
              VerticalDivider(width: 1, color: colors.outlineVariant),
              // Last in the row: the RTL layout lays children out from the
              // right, so the lesson menu lands at the left edge exactly as
              // it does in the desktop shell.
              SizedBox(
                width: constraints.maxWidth < AppBreakpoints.compactDesktop
                    ? 264
                    : 304,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: BorderDirectional(
                      start: BorderSide(color: colors.outlineVariant),
                    ),
                  ),
                  child: menu,
                ),
              ),
            ],
          ),
        );
      },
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
