import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/sync/services/firestore_sync_service.dart';

void main() {
  test('summarizes received, uploaded, and conflict changes independently', () {
    final preview = SyncPreview(
      backupId: 'backup-1',
      createdAt: DateTime.utc(2026, 8, 28),
      changes: const [
        SyncChange(
          id: 'lesson-1',
          entity: SyncEntity.lesson,
          direction: SyncDirection.receive,
          title: 'ریاضی',
          summary: 'نسخهٔ جدیدتر دریافت می‌شود',
          remoteData: {},
        ),
        SyncChange(
          id: 'lesson-2',
          entity: SyncEntity.lesson,
          direction: SyncDirection.receive,
          title: 'فیزیک',
          summary: 'تعارض هم‌زمان',
          remoteData: {},
          requiresExplicitApproval: true,
        ),
        SyncChange(
          id: 'review-1',
          entity: SyncEntity.review,
          direction: SyncDirection.upload,
          title: 'مرور',
          summary: 'رکورد محلی جدید ارسال می‌شود',
          remoteData: null,
        ),
      ],
    );

    expect(preview.receivedCount, 2);
    expect(preview.uploadCount, 1);
    expect(preview.conflictCount, 1);
    expect(preview.changes[1].requiresExplicitApproval, isTrue);
  });
}
