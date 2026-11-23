import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/services/firestore_sync_service.dart';
import 'package:study_review_tracker/widgets/sync_center_dialog.dart';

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
}
