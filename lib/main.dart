import 'dart:async';
import 'dart:io' show Platform;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import './core/config/app_config.dart';
import './core/config/sync_config.dart';
import './core/logging/app_logger.dart';
import './core/platform/app_menu.dart';
import './core/platform/open_with_timeout.dart';
import './core/platform/tray_service.dart';
import './core/platform/window_service.dart';
import './shared/data/app_database.dart';
import './features/lessons/data/lesson_repository.dart';
import './features/review/data/review_repository.dart';
import './features/home/screens/home_screen.dart';
import './features/settings/services/theme_preference_service.dart';
import './shared/theme/app_theme.dart';
import './shared/widgets/common/async_state_view.dart';
import './features/review/windows/review_overlay.dart';
import './features/updates/services/app_updater.dart';

/// Repairs a half-finished update before the window or database opens, so a
/// crash or power loss during an update cannot block the next start.
Future<void> _recoverInterruptedUpdate() async {
  try {
    final result = await AppUpdater().recoverInterruptedUpdate();
    if (result.foundLeftovers) {
      AppLogger.instance.info(
        'Startup: update recovery restored=${result.restoredFrom.name} '
        'removed=${result.removedLeftovers}',
      );
    }
  } catch (error) {
    AppLogger.instance.warning(
      'Startup: recovering an interrupted update failed',
      error: error,
    );
  }
}

Future<void> main() async {
  final startupStopwatch = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    final windowController = await WindowController.fromCurrentEngine();
    if (windowController.arguments == 'review-overlay') {
      // The overlay runs in its own engine and configures its own window.
      runApp(const ReviewOverlayApp());
      return;
    }
  }

  await AppLogger.instance.initialize();
  AppLogger.installGlobalHandlers();
  AppLogger.instance.info(
    'Starting up: v${AppConfig.releaseVersion} (db v${AppConfig.dbVersion})',
  );
  await _recoverInterruptedUpdate();

  // A protected minimum size and remembered geometry. window_manager was
  // already a dependency but only the overlay used it, so the main window reset
  // to 1280x720 at (10,10) on every launch.
  await WindowService.instance.initialize();
  AppLogger.instance.info(
    'Startup: window ready in ${startupStopwatch.elapsedMilliseconds}ms',
  );

  if (SyncConfig.isConfigured) {
    try {
      if (Platform.isAndroid) {
        await Firebase.initializeApp();
      } else {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: SyncConfig.firebaseApiKey,
            appId: SyncConfig.firebaseAppId,
            messagingSenderId: SyncConfig.firebaseMessagingSenderId,
            projectId: SyncConfig.firebaseProjectId,
            storageBucket: SyncConfig.firebaseStorageBucket,
            authDomain: SyncConfig.firebaseAuthDomain,
          ),
        );
      }
    } catch (e, stackTrace) {
      // Local SQLite is the real source of truth - cloud sync just will not be
      // available this session (offline on first launch, for example).
      AppLogger.instance.warning(
        'Firebase init failed, continuing without cloud sync',
        error: e,
      );
      AppLogger.instance.debug(stackTrace.toString());
    }
  } else {
    AppLogger.instance.info('Firebase not configured; running local-only');
  }

  runApp(StudyReviewTrackerApp(trayService: TrayService()));
}

Future<AppDatabase> _openDatabaseWithTimeout() {
  final stopwatch = Stopwatch()..start();
  // A plain `Future.timeout` left the late handle open, and on Windows that
  // locks the file the failure screen asks the user to reopen. The helper
  // releases whatever arrives after the deadline.
  return openWithTimeout<AppDatabase>(
    open: () => AppDatabase.open().then((db) {
      AppLogger.instance.info(
        'Startup: database opened in ${stopwatch.elapsedMilliseconds}ms',
      );
      return db;
    }),
    timeout: const Duration(seconds: 20),
    release: _releaseAbandonedDatabase,
    timeoutError: TimeoutException(
      'باز کردن پایگاه داده بیش از ۲۰ ثانیه طول کشید.\n\n'
      'لطفاً برنامه را ببندید و دوباره اجرا کنید. اگر مشکل ادامه داشت، '
      'فضای ذخیره‌سازی دستگاه را بررسی کنید.',
    ),
  );
}

/// Closes a database whose open finished only after the startup timeout gave
/// up on it. A handle that will not close has nothing left to release; the
/// timeout the user is looking at is the error worth reporting.
Future<void> _releaseAbandonedDatabase(AppDatabase db) async {
  try {
    await db.close();
  } catch (error) {
    AppLogger.instance.warning(
      'Closing a database the startup timeout abandoned failed',
      error: error,
    );
  }
}

class StudyReviewTrackerApp extends StatefulWidget {
  const StudyReviewTrackerApp({super.key, this.trayService});

  /// Created in [main] and handed to the mounted shell, so the tray starts
  /// only with the main window (not the review overlay) and can be disposed
  /// with it. Tests leave this null unless they use a fake adapter.
  final TrayService? trayService;

  @override
  State<StudyReviewTrackerApp> createState() => _StudyReviewTrackerAppState();
}

class _StudyReviewTrackerAppState extends State<StudyReviewTrackerApp> {
  ThemeMode _themeMode = ThemeMode.system;
  final _themePreferenceService = const ThemePreferenceService();
  late Future<AppDatabase> _databaseFuture;

  /// Built once from the opened database rather than on every rebuild, so
  /// cycling the theme does not allocate a new repository pair.
  LessonRepository? _lessonRepository;
  ReviewRepository? _reviewRepository;

  @override
  void initState() {
    super.initState();
    _databaseFuture = _openDatabaseWithTimeout();
    unawaited(_restoreThemeMode());
  }

  Future<void> _restoreThemeMode() async {
    final savedThemeMode = await _themePreferenceService.load();
    if (!mounted) return;
    setState(() => _themeMode = savedThemeMode);
  }

  void _cycleThemeMode() {
    final nextThemeMode = switch (_themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    setState(() => _themeMode = nextThemeMode);
    unawaited(_themePreferenceService.save(nextThemeMode));
  }

  void _retryDatabase() {
    setState(() {
      _lessonRepository = null;
      _reviewRepository = null;
      _databaseFuture = _openDatabaseWithTimeout();
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ردیاب مرور مطالعه',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(brightness: Brightness.light),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: _themeMode,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Only fa_IR is offered: the interface, the calendar, and the week start
      // are all Persian. Listing en_US as "supported" implied a language
      // switcher that does not exist.
      supportedLocales: const [Locale('fa', 'IR')],
      locale: const Locale('fa', 'IR'),
      home: _maybeWrapWithMenuBar(
        FutureBuilder<AppDatabase>(
          future: _databaseFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text('در حال آماده‌سازی فضای مطالعه…'),
                    ],
                  ),
                ),
              );
            }
            if (snapshot.hasError) {
              return Scaffold(
                body: ErrorStateView(
                  title: 'راه‌اندازی ردیاب مرور مطالعه انجام نشد',
                  message: snapshot.error.toString(),
                  onRetry: () async => _retryDatabase(),
                ),
              );
            }
            final appDatabase = snapshot.requireData;
            _lessonRepository ??= LessonRepository(appDatabase.db);
            _reviewRepository ??= ReviewRepository(appDatabase.db);
            return HomeScreen(
              lessonRepository: _lessonRepository!,
              reviewRepository: _reviewRepository!,
              themeMode: _themeMode,
              onCycleThemeMode: _cycleThemeMode,
              trayService: widget.trayService,
            );
          },
        ),
      ),
    );
  }

  /// Flutter renders `PlatformMenuBar` only on macOS; on Windows/Linux the
  /// tray's context menu provides the same show/hide/exit actions.
  Widget _maybeWrapWithMenuBar(Widget child) {
    if (!Platform.isMacOS) return child;
    return buildAppMenuBar(
      onShowWindow: () => unawaited(WindowService.instance.showMainWindow()),
      onHideWindow: () => unawaited(WindowService.instance.hideMainWindow()),
      onExit: () => unawaited(WindowService.instance.requestExit()),
      child: child,
    );
  }
}
