import 'dart:async';
import 'dart:io' show Platform;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'config/sync_config.dart';
import 'data/app_database.dart';
import 'data/lesson_repository.dart';
import 'data/review_repository.dart';
import 'screens/home_screen.dart';
import 'services/theme_preference_service.dart';
import 'theme/app_theme.dart';
import 'windows/review_overlay.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    final windowController = await WindowController.fromCurrentEngine();
    if (windowController.arguments == 'review-overlay') {
      runApp(const ReviewOverlayApp());
      return;
    }
  }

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
  } catch (e) {
    // Local SQLite is the real source of truth - cloud sync just won't be
    // available this session (e.g. offline on first launch, or the
    // SyncConfig placeholders haven't been filled in yet).
    debugPrint('Firebase init failed, continuing without cloud sync: $e');
  }

  runApp(const StudyReviewTrackerApp());
}

Future<AppDatabase> _openDatabaseWithTimeout() {
  return AppDatabase.open().timeout(
    const Duration(seconds: 20),
    onTimeout: () => throw TimeoutException(
      'باز کردن پایگاه داده بیش از ۲۰ ثانیه طول کشید.\n\n'
      'لطفاً برنامه را ببندید و دوباره اجرا کنید. اگر مشکل ادامه داشت، '
      'فضای ذخیره‌سازی دستگاه را بررسی کنید.',
    ),
  );
}

class StudyReviewTrackerApp extends StatefulWidget {
  const StudyReviewTrackerApp({super.key});

  @override
  State<StudyReviewTrackerApp> createState() => _StudyReviewTrackerAppState();
}

class _StudyReviewTrackerAppState extends State<StudyReviewTrackerApp> {
  ThemeMode _themeMode = ThemeMode.system;
  final _themePreferenceService = const ThemePreferenceService();
  late final Future<AppDatabase> _databaseFuture;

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
      supportedLocales: const [
        Locale('fa', 'IR'),
        Locale('en', 'US'),
      ],
      locale: const Locale('fa', 'IR'),
      home: FutureBuilder<AppDatabase>(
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
            return _StartupErrorApp(message: snapshot.error.toString());
          }
          final appDatabase = snapshot.requireData;
          return HomeScreen(
            lessonRepository: LessonRepository(appDatabase.db),
            reviewRepository: ReviewRepository(appDatabase.db),
            themeMode: _themeMode,
            onCycleThemeMode: _cycleThemeMode,
          );
        },
      ),
    );
  }
}

class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: Colors.red),
                const SizedBox(height: 16),
                const Text(
                  'راه‌اندازی ردیاب مرور مطالعه انجام نشد',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
