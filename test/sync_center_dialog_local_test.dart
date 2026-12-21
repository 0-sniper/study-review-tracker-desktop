import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/sync/services/firestore_sync_service.dart';
import 'package:study_review_tracker/features/sync/widgets/sync_center_dialog.dart';

/// The restore path reads the local `sync_backups` table only, so a build with
/// no Firebase project must still open this window and offer it.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late FirestoreSyncService service;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    service = FirestoreSyncService(
      database: appDatabase.db,
      onApplied: () async {},
    );
  });

  tearDown(() async {
    await appDatabase.close();
  });

  testWidgets(
      'a local-only build still opens the sync centre and offers restore',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Center(child: SyncCenterDialog(service: service))),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      find.text(FirestoreSyncService.unavailableMessage),
      findsOneWidget,
    );
    expect(find.text('بازگردانی پشتیبان'), findsOneWidget);
  });

  testWidgets(
      'a corrupt local snapshot shows its error in a local-only build and changes nothing',
      (tester) async {
    await tester.runAsync(
      () => appDatabase.db.insert('sync_backups', {
        'backup_id': 'broken-backup',
        'created_at': '2026-08-20T10:00:00.000Z',
        'state': 'manual',
        'summary': '{"lessons":1,"reviews":0}',
        'payload': 'not json',
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Center(child: SyncCenterDialog(service: service))),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('بازگردانی پشتیبان'));
    await tester.pump();
    for (var i = 0; i < 10 && find.byType(ListTile).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(find.byType(ListTile), findsOneWidget);
    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'بازگردانی'));
    await tester.pump();
    for (var i = 0;
        i < 10 && find.text('پروندهٔ پشتیبان خوانا نیست.').evaluate().isEmpty;
        i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }

    expect(find.text('پروندهٔ پشتیبان خوانا نیست.'), findsOneWidget);
    final storedLessons =
        await tester.runAsync(() => appDatabase.db.query('lessons'));
    final storedReviews =
        await tester.runAsync(() => appDatabase.db.query('review_sessions'));
    expect(storedLessons, isEmpty);
    expect(storedReviews, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
