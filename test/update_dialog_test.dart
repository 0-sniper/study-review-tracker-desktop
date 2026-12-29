import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/config/app_config.dart';
import 'package:study_review_tracker/core/platform/external_opener.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/updates/models/app_release.dart';
import 'package:study_review_tracker/features/updates/services/app_updater.dart';
import 'package:study_review_tracker/features/updates/services/release_downloader.dart';
import 'package:study_review_tracker/features/updates/services/update_applier.dart';
import 'package:study_review_tracker/features/updates/services/update_service.dart';
import 'package:study_review_tracker/features/updates/widgets/update_dialog.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';

import 'support/home_shell_harness.dart';

class _StubFeed implements ReleaseFeed {
  _StubFeed(this.responses);

  final List<Map<String, dynamic>?> responses;
  Completer<void>? gate;
  int calls = 0;

  @override
  Future<Map<String, dynamic>?> latestRelease() async {
    calls++;
    if (gate != null) await gate!.future;
    if (responses.isEmpty) return null;
    final index =
        calls - 1 < responses.length ? calls - 1 : responses.length - 1;
    return responses[index];
  }
}

class _StubDownloader implements ReleaseDownloader {
  final List<AppReleaseAsset> assets = [];
  final List<Directory> directories = [];
  DownloadProgress? progress;
  Completer<void>? hold;
  Object? error;
  File? file;
  bool wasCancelled = false;
  bool Function()? lastCancelCheck;

  @override
  Future<File> download(
    AppReleaseAsset asset, {
    required Directory directory,
    DownloadProgress? onProgress,
    bool Function()? isCancelled,
  }) async {
    assets.add(asset);
    directories.add(directory);
    progress = onProgress;
    lastCancelCheck = isCancelled;
    onProgress?.call(50, 100);
    if (hold != null) {
      await hold!.future;
      if (isCancelled?.call() ?? false) {
        wasCancelled = true;
        throw const UpdateDownloadCancelled();
      }
    }
    if (error != null) throw error!;
    return file!;
  }
}

class _StubOpener implements ExternalOpener {
  final List<Uri> urls = [];
  final List<String> folders = [];
  bool result = true;

  @override
  Future<bool> openUrl(Uri uri) async {
    urls.add(uri);
    return result;
  }

  @override
  Future<bool> openFolder(String path) async {
    folders.add(path);
    return result;
  }
}

class _StubApplier implements UpdateApplier {
  final List<File> archives = [];
  final List<Directory> targets = [];
  Object? error;

  @override
  Future<UpdateApplyResult> apply(
    File archive,
    Directory installDirectory,
  ) async {
    archives.add(archive);
    targets.add(installDirectory);
    if (error != null) throw error!;
    return UpdateApplyResult(
      installDirectory: installDirectory,
      appliedFiles: 32,
    );
  }

  @override
  Future<UpdateApplyResult> applyAfterExit(
    File archive,
    Directory installDirectory, {
    required int processId,
  }) async {
    final result = await apply(archive, installDirectory);
    return UpdateApplyResult(
      installDirectory: result.installDirectory,
      appliedFiles: result.appliedFiles,
      deferred: true,
    );
  }

  @override
  Future<UpdateRecoveryResult> recoverInterruptedApply(
    Directory installDirectory,
  ) async =>
      UpdateRecoveryResult(installDirectory: installDirectory);
}

Map<String, dynamic> releaseJson(String tag) => <String, dynamic>{
      'tag_name': tag,
      'name': 'Study Review Tracker $tag',
      'body': 'اصلاح خطاها',
      'html_url':
          'https://github.com/0-sniper/study-review-tracker-desktop/releases/tag/$tag',
      'assets': <Object?>[
        <String, dynamic>{
          'name': AppRelease.windowsZipName,
          'browser_download_url':
              'https://github.com/0-sniper/study-review-tracker-desktop/releases/download/$tag/${AppRelease.windowsZipName}',
          'size': 13000000,
        },
      ],
    };

void main() {
  sqfliteFfiInit();

  group('faVersionLabel', () {
    test('uses Persian digits and names the build when there is one', () {
      expect(faVersionLabel('v1.5.31-51-f341039'), '۱.۵.۳۱ (ساخت ۵۱)');
      expect(faVersionLabel('1.5.31+51'), '۱.۵.۳۱ (ساخت ۵۱)');
      expect(faVersionLabel('v1.5.32'), '۱.۵.۳۲');
      expect(faVersionLabel('1.5.31-beta.1'), '۱.۵.۳۱ (beta.۱)');
      expect(faVersionLabel('  '), '');
    });
  });

  group('UpdateDialog', () {
    late _StubDownloader downloader;
    late _StubOpener opener;
    late _StubApplier applier;
    late int exitCalls;
    late Directory temp;

    setUp(() async {
      downloader = _StubDownloader();
      opener = _StubOpener();
      applier = _StubApplier();
      exitCalls = 0;
      temp = await Directory.systemTemp.createTemp('srt_dialog_test');
    });

    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    AppUpdater updaterFor(
      _StubFeed feed, {
      bool canDownload = true,
      bool canApply = true,
      bool isWindows = false,
    }) =>
        AppUpdater(
          service: UpdateService(
            feed: feed,
            installedVersion: '1.5.31+51',
          ),
          downloader: downloader,
          applier: applier,
          opener: opener,
          downloadDirectory: () async => temp,
          canDownload: canDownload,
          canApply: canApply,
          isWindowsPlatform: isWindows,
          exitApp: () async {
            exitCalls++;
          },
        );

    Future<void> openDialog(WidgetTester tester, AppUpdater updater) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showUpdateDialog(context, updater: updater),
                  child: const Text('باز کن'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('باز کن'));
      await tester.pump();
      await tester.pumpAndSettle();
    }

    testWidgets('shows the checking state until the answer arrives',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')])
        ..gate = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      showUpdateDialog(context, updater: updaterFor(feed)),
                  child: const Text('باز کن'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('باز کن'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('در حال بررسی به‌روزرسانی…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      feed.gate!.complete();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('در حال بررسی به‌روزرسانی…'), findsNothing);
      expect(find.textContaining('در دسترس است'), findsOneWidget);
    });

    testWidgets('an available update shows notes, downloads and reveals it',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      final saved = File('${temp.path}/StudyReviewTracker-Windows-x64.zip');
      downloader
        ..file = saved
        ..hold = Completer<void>();
      await openDialog(tester, updaterFor(feed));

      expect(find.text('نسخهٔ ۱.۵.۳۲ (ساخت ۵۲) در دسترس است.'), findsOneWidget);
      expect(
        find.textContaining('نسخهٔ فعلی: ۱.۵.۳۸ (ساخت ۵۸)'),
        findsOneWidget,
      );
      expect(find.text('اصلاح خطاها'), findsOneWidget);
      expect(find.textContaining('۱۲٫۴ مگابایت'), findsOneWidget);

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();

      expect(find.text('در حال دریافت نسخهٔ جدید'), findsOneWidget);
      expect(find.text('دریافت شد: ۵۰٪'), findsOneWidget);

      downloader.hold!.complete();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('نسخهٔ جدید ذخیره شد.'), findsOneWidget);
      expect(find.text(saved.path), findsOneWidget);
      expect(
        find.textContaining(
          'برنامه خودش فایل‌های نسخهٔ جدید را جایگزین می‌کند',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('بستهٔ جدید را جایگزین کن'),
        findsNothing,
        reason: 'the app installs the bundle itself; the user is not asked to',
      );
      expect(downloader.assets.single.name, AppRelease.windowsZipName);
      expect(downloader.directories.single.path, temp.path);

      await tester.tap(find.text('باز کردن پوشه'));
      await tester.pumpAndSettle();
      expect(opener.folders, [temp.path]);
    });

    testWidgets('a downloaded bundle installs in place and asks for a restart',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      final saved = File('${temp.path}/StudyReviewTracker-Windows-x64.zip');
      downloader.file = saved;
      await openDialog(tester, updaterFor(feed));

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('نصب به‌روزرسانی'), findsOneWidget);

      await tester.tap(find.text('نصب به‌روزرسانی'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(applier.archives.single.path, saved.path);
      expect(applier.targets, hasLength(1));
      expect(find.text('نسخهٔ جدید نصب شد.'), findsOneWidget);
      expect(
        find.text('برنامه را ببند و دوباره باز کن تا نسخهٔ جدید اجرا شود.'),
        findsOneWidget,
      );
      expect(exitCalls, 0);
    });

    testWidgets('a Windows deferred install closes the app for the helper',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      downloader.file = File('${temp.path}/StudyReviewTracker-Windows-x64.zip');
      await openDialog(tester, updaterFor(feed, isWindows: true));

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();
      await tester.pumpAndSettle();
      await tester.tap(find.text('نصب به‌روزرسانی'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(applier.archives, hasLength(1));
      expect(find.text('نسخهٔ جدید نصب شد.'), findsOneWidget);
      expect(
        find.text('برنامه بسته می‌شود و نسخهٔ جدید باز می‌شود.'),
        findsOneWidget,
      );
      expect(exitCalls, 0);
      await tester.pump(const Duration(milliseconds: 1300));
      expect(exitCalls, 1);
    });

    testWidgets('closing the dialog before the deferred handoff still exits',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      downloader.file = File('${temp.path}/StudyReviewTracker-Windows-x64.zip');
      await openDialog(tester, updaterFor(feed, isWindows: true));

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();
      await tester.pumpAndSettle();
      await tester.tap(find.text('نصب به‌روزرسانی'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('نسخهٔ جدید نصب شد.'), findsOneWidget);

      await tester.tap(find.text('بستن'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(exitCalls, 0);
      await tester.pump(const Duration(milliseconds: 1300));
      expect(
        exitCalls,
        1,
        reason: 'the helper must not wait for an app that never exits',
      );
    });

    testWidgets('a failed install keeps the old copy and can be retried',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      downloader.file = File('${temp.path}/StudyReviewTracker-Windows-x64.zip');
      applier.error = const UpdateApplyException(
        'فایل اجرایی یا DLL نسخهٔ جدید سالم نیست.',
      );
      await openDialog(tester, updaterFor(feed));

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();
      await tester.pumpAndSettle();
      await tester.tap(find.text('نصب به‌روزرسانی'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.textContaining('نصب نسخهٔ جدید ناموفق بود'), findsOneWidget);
      expect(find.textContaining('DLL نسخهٔ جدید سالم نیست'), findsOneWidget);
      expect(find.text('نسخهٔ قبلی دست‌نخورده ماند.'), findsOneWidget);

      applier.error = null;
      await tester.tap(find.text('تلاش دوباره'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('نسخهٔ جدید نصب شد.'), findsOneWidget);
    });

    testWidgets('a failed rollback does not claim the old copy is untouched',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      downloader.file = File('${temp.path}/StudyReviewTracker-Windows-x64.zip');
      applier.error = const UpdateApplyException(
        'جایگزینی نسخهٔ جدید ممکن نشد.',
        oldCopyIntact: false,
      );
      await openDialog(tester, updaterFor(feed));

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();
      await tester.pumpAndSettle();
      await tester.tap(find.text('نصب به‌روزرسانی'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.textContaining('نصب نسخهٔ جدید ناموفق بود'), findsOneWidget);
      expect(find.text('نسخهٔ قبلی دست‌نخورده ماند.'), findsNothing);
      expect(
        find.textContaining('برای بازیابی نسخهٔ سالم'),
        findsOneWidget,
      );

      applier.error = null;
      await tester.tap(find.text('تلاش دوباره'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('نسخهٔ جدید نصب شد.'), findsOneWidget);
    });

    testWidgets('no download button is offered without the Windows bundle',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      await openDialog(tester, updaterFor(feed, canDownload: false));

      expect(find.text('دریافت نسخهٔ جدید'), findsNothing);
      expect(find.text('صفحهٔ انتشار'), findsOneWidget);
      await tester.tap(find.text('صفحهٔ انتشار'));
      await tester.pumpAndSettle();
      expect(opener.urls.single.path, contains('/releases/tag/'));
    });

    testWidgets('up to date shows the installed build and no download action',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.31-51-f341039')]);
      await openDialog(tester, updaterFor(feed));

      expect(
        find.text('برنامه به‌روز است. نسخهٔ نصب‌شده ۱.۵.۳۸ (ساخت ۵۸) است.'),
        findsOneWidget,
      );
      expect(find.text('دریافت نسخهٔ جدید'), findsNothing);
      expect(find.text('تلاش دوباره'), findsNothing);
    });

    testWidgets('a failed check can be retried and offers the releases page',
        (tester) async {
      final feed = _StubFeed([null, releaseJson('v1.5.31-51-f341039')]);
      await openDialog(tester, updaterFor(feed));

      expect(
        find.textContaining('بررسی به‌روزرسانی ممکن نشد'),
        findsOneWidget,
      );
      await tester.tap(find.text('صفحهٔ انتشار'));
      await tester.pumpAndSettle();
      expect(opener.urls.single, AppConfig.releasesPageUri);

      await tester.tap(find.text('تلاش دوباره'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.textContaining('برنامه به‌روز است'), findsOneWidget);
      expect(feed.calls, 2);
    });

    testWidgets('a download failure stays visible and can be retried',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      final saved = File('${temp.path}/StudyReviewTracker-Windows-x64.zip');
      downloader
        ..error = const UpdateDownloadException(
          'رونوشت فایل دریافت‌شده با نسخهٔ رسمی یکسان نیست.',
        )
        ..file = saved;
      await openDialog(tester, updaterFor(feed));

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(
        find.textContaining('دریافت نسخهٔ جدید ناموفق بود'),
        findsOneWidget,
      );
      expect(find.textContaining('رونوشت فایل'), findsOneWidget);

      downloader.error = null;
      await tester.tap(find.text('تلاش دوباره'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('نسخهٔ جدید ذخیره شد.'), findsOneWidget);
    });

    testWidgets('cancelling a download returns to the release view',
        (tester) async {
      final feed = _StubFeed([releaseJson('v1.5.32-52-abc1234')]);
      downloader
        ..file = File('${temp.path}/StudyReviewTracker-Windows-x64.zip')
        ..hold = Completer<void>();
      await openDialog(tester, updaterFor(feed));

      await tester.tap(find.text('دریافت نسخهٔ جدید'));
      await tester.pump();
      expect(find.text('لغو دریافت'), findsOneWidget);

      await tester.tap(find.text('لغو دریافت'));
      await tester.pump();
      expect(find.text('دریافت نسخهٔ جدید'), findsOneWidget);
      expect(find.text('نسخهٔ جدید ذخیره شد.'), findsNothing);

      downloader.hold!.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(downloader.wasCancelled, isTrue);
      expect(find.text('دریافت نسخهٔ جدید'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('HomeScreen menu', () {
    late AppDatabase appDatabase;
    late LessonRepository lessons;
    late ReviewRepository reviews;

    setUp(() async {
      SharedPreferences.setMockInitialValues(const {});
      installDesktopWindowMocks();
      appDatabase = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      lessons = LessonRepository(appDatabase.db);
      reviews = ReviewRepository(appDatabase.db);
    });

    tearDown(() async {
      WindowService.instance.confirmClose = null;
      await appDatabase.close();
    });

    testWidgets('the settings menu opens the update dialog', (tester) async {
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final feed = _StubFeed([releaseJson('v1.5.31-51-f341039')]);
      final updater = AppUpdater(
        service: UpdateService(feed: feed, installedVersion: '1.5.31+51'),
        downloader: _StubDownloader(),
        opener: _StubOpener(),
        downloadDirectory: () async => Directory.systemTemp,
        canDownload: false,
      );
      await pumpHomeShell(
        tester,
        appShell(
          Scaffold(
            body: HomeScreen(
              lessonRepository: lessons,
              reviewRepository: reviews,
              themeMode: ThemeMode.light,
              onCycleThemeMode: () {},
              updater: updater,
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('تنظیمات و داده‌ها'));
      await tester.pumpAndSettle();
      final entry = find.text('بررسی به‌روزرسانی');
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('به‌روزرسانی برنامه'), findsWidgets);
      expect(find.textContaining('برنامه به‌روز است'), findsOneWidget);
      expect(feed.calls, 1);
      expect(tester.takeException(), isNull);
    });
  });
}
