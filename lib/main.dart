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
      'Opening the database timed out after 20 seconds.\n\n'
      'If you are running this in a browser: open DevTools (F12) → Console '
      'and look for the actual error - the web database backend '
      '(sqflite_common_ffi_web) communicates through a background worker '
      'that can fail silently. Try a hard refresh, or clear this site\'s '
      'storage/service workers and reload.\n\n'
      'For a fully offline, browser-free experience, run this app as a '
      'native desktop build instead: flutter run -d windows',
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
  late final Future<AppDatabase> _databaseFuture;

  @override
  void initState() {
    super.initState();
    _databaseFuture = _openDatabaseWithTimeout();
  }

  void _cycleThemeMode() {
    setState(() {
      if (_themeMode == ThemeMode.system) {
        _themeMode = ThemeMode.light;
      } else if (_themeMode == ThemeMode.light) {
        _themeMode = ThemeMode.dark;
      } else {
        _themeMode = ThemeMode.system;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Study Review Tracker',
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
                    Text('Opening database...'),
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
                  'Study Review Tracker could not start',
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
