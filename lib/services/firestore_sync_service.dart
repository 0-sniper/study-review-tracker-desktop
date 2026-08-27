import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:sqflite/sqflite.dart';

import '../utils/sync_utils.dart';

enum SyncDirection { receive, upload }

enum SyncEntity { lesson, review }

class SyncChange {
  const SyncChange({
    required this.id,
    required this.entity,
    required this.direction,
    required this.title,
    required this.summary,
    required this.remoteData,
    this.requiresExplicitApproval = false,
  });

  final String id;
  final SyncEntity entity;
  final SyncDirection direction;
  final String title;
  final String summary;
  final Map<String, dynamic>? remoteData;

  /// Conflicts are never applied by default; the user must opt in explicitly.
  final bool requiresExplicitApproval;
}

class SyncPreview {
  const SyncPreview({
    required this.backupId,
    required this.changes,
    required this.createdAt,
  });

  final String backupId;
  final List<SyncChange> changes;
  final DateTime createdAt;

  int get receivedCount => changes
      .where((change) => change.direction == SyncDirection.receive)
      .length;
  int get uploadCount => changes
      .where((change) => change.direction == SyncDirection.upload)
      .length;
  int get conflictCount =>
      changes.where((change) => change.requiresExplicitApproval).length;
}

class SyncApplyResult {
  const SyncApplyResult({required this.received, required this.uploaded});

  final int received;
  final int uploaded;
}

/// Explicit, user-reviewed sync for Firestore. Local SQLite remains the
/// immediate source of truth; a complete local snapshot is saved before every
/// prepared sync batch and remote changes are not applied until confirmed.
class FirestoreSyncService {
  FirestoreSyncService({required this.database, required this.onApplied});

  static const _maxLocalBackups = 12;

  final Database database;
  final Future<void> Function() onApplied;

  User? get user => FirebaseAuth.instance.currentUser;
  bool get isSignedIn => user != null;

  Future<String?> signIn(String email, String password) async {
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (_) {
      return 'ورود انجام نشد. اتصال اینترنت و اطلاعات ورود را بررسی کنید.';
    }
  }

  Future<String?> register(String email, String password) async {
    try {
      final credential =
          await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final signedInUser = credential.user;
      if (signedInUser != null) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(signedInUser.uid)
            .set({
          'email': signedInUser.email,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        }, SetOptions(merge: true));
      }
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (_) {
      return 'ساخت حساب انجام نشد. اتصال اینترنت را بررسی کنید.';
    }
  }

  Future<void> signOut() => FirebaseAuth.instance.signOut();

  String syncErrorMessage(Object error) {
    if (error is FirebaseAuthException) return _authMessage(error);
    if (error is FirebaseException) {
      return switch (error.code) {
        'unavailable' ||
        'deadline-exceeded' =>
          'اتصال اینترنت پایدار نیست. اتصال را بررسی و دوباره تلاش کنید.',
        'permission-denied' => 'دسترسی همگام‌سازی برای این حساب مجاز نیست.',
        'unauthenticated' => 'جلسهٔ ورود منقضی شده است. دوباره وارد حساب شوید.',
        'failed-precondition' =>
          'تنظیمات همگام‌سازی کامل نیست. بعداً دوباره تلاش کنید.',
        _ => 'همگام‌سازی انجام نشد. اتصال و حساب کاربری را بررسی کنید.',
      };
    }
    if (error is StateError) return error.message.toString();
    return 'همگام‌سازی انجام نشد. بعداً دوباره تلاش کنید.';
  }

  Future<SyncPreview> prepare() async {
    final signedInUser = user;
    if (signedInUser == null) {
      throw StateError('ابتدا وارد حساب Firebase شوید.');
    }

    final backupId = newSyncId();
    final now = DateTime.now().toUtc();
    final lessons = await database.query('lessons');
    final reviews = await database.query('review_sessions');
    await database.insert('sync_backups', {
      'backup_id': backupId,
      'created_at': now.toIso8601String(),
      'state': 'prepared',
      'summary':
          jsonEncode({'lessons': lessons.length, 'reviews': reviews.length}),
      'payload': jsonEncode({'lessons': lessons, 'reviews': reviews}),
    });
    await _trimLocalBackups();

    final root =
        FirebaseFirestore.instance.collection('users').doc(signedInUser.uid);
    final snapshots = await Future.wait(
        [root.collection('lessons').get(), root.collection('reviews').get()]);
    final remoteLessons = {
      for (final doc in snapshots[0].docs) doc.id: doc.data(),
    };
    final remoteReviews = {
      for (final doc in snapshots[1].docs) doc.id: doc.data(),
    };

    final changes = <SyncChange>[];
    _compareCollection(
      localRows: lessons,
      remoteRows: remoteLessons,
      entity: SyncEntity.lesson,
      changes: changes,
    );
    _compareCollection(
      localRows: reviews,
      remoteRows: remoteReviews,
      entity: SyncEntity.review,
      changes: changes,
    );
    return SyncPreview(backupId: backupId, changes: changes, createdAt: now);
  }

  void _compareCollection({
    required List<Map<String, Object?>> localRows,
    required Map<String, Map<String, dynamic>> remoteRows,
    required SyncEntity entity,
    required List<SyncChange> changes,
  }) {
    final localBySyncId = <String, Map<String, Object?>>{
      for (final row in localRows)
        if (row['sync_id'] is String) row['sync_id'] as String: row,
    };

    for (final entry in remoteRows.entries) {
      final local = localBySyncId.remove(entry.key);
      if (local == null) {
        changes.add(_remoteChange(
            entry.key, entity, entry.value, 'رکورد جدید دریافت می‌شود'));
        continue;
      }
      final localTime = _date(local['updated_at']);
      final remoteTime = _date(entry.value['updatedAt']);
      if (remoteTime.isAfter(localTime)) {
        changes.add(_remoteChange(
            entry.key, entity, entry.value, 'نسخهٔ جدیدتر دریافت می‌شود'));
      } else if (localTime.isAfter(remoteTime)) {
        changes.add(_localChange(
            entry.key, entity, local, 'نسخهٔ محلی جدیدتر ارسال می‌شود'));
      } else if (entity == SyncEntity.lesson &&
          _hasLessonConflict(local, entry.value)) {
        changes.add(_remoteChange(
          entry.key,
          entity,
          entry.value,
          'تعارض هم‌زمان؛ نسخهٔ ابری فقط با تأیید شما جایگزین می‌شود',
          requiresExplicitApproval: true,
        ));
      }
    }

    for (final entry in localBySyncId.entries) {
      changes.add(_localChange(
          entry.key, entity, entry.value, 'رکورد محلی جدید ارسال می‌شود'));
    }
  }

  SyncChange _remoteChange(
    String id,
    SyncEntity entity,
    Map<String, dynamic> data,
    String summary, {
    bool requiresExplicitApproval = false,
  }) {
    return SyncChange(
      id: id,
      entity: entity,
      direction: SyncDirection.receive,
      title: _titleFor(entity, data),
      summary: summary,
      remoteData: {...data, 'syncId': id},
      requiresExplicitApproval: requiresExplicitApproval,
    );
  }

  bool _hasLessonConflict(
    Map<String, Object?> local,
    Map<String, dynamic> remote,
  ) {
    return local['name'] != remote['name'] ||
        local['category'] != remote['category'] ||
        local['description'] != remote['description'] ||
        ((local['is_archived'] as int? ?? 0) != 0) !=
            (remote['isArchived'] == true) ||
        local['deleted_at'] != remote['deletedAt'];
  }

  SyncChange _localChange(
    String id,
    SyncEntity entity,
    Map<String, Object?> row,
    String summary,
  ) {
    return SyncChange(
      id: id,
      entity: entity,
      direction: SyncDirection.upload,
      title: _titleFor(entity, row),
      summary: summary,
      remoteData: null,
    );
  }

  Future<SyncApplyResult> apply(
      SyncPreview preview, Set<String> acceptedChangeIds) async {
    final signedInUser = user;
    if (signedInUser == null) {
      throw StateError('جلسهٔ ورود منقضی شده است. دوباره وارد شوید.');
    }

    var received = 0;
    for (final change in preview.changes) {
      if (change.direction != SyncDirection.receive ||
          !acceptedChangeIds.contains(change.id)) {
        continue;
      }
      if (change.remoteData == null) continue;
      if (change.entity == SyncEntity.lesson) {
        await _applyRemoteLesson(change.remoteData!);
      } else {
        await _applyRemoteReview(change.remoteData!);
      }
      received++;
    }

    final root =
        FirebaseFirestore.instance.collection('users').doc(signedInUser.uid);
    final deviceId = await _deviceId();
    final uploadChangeIds = preview.changes
        .where((change) => change.direction == SyncDirection.upload)
        .map((change) => change.id)
        .toSet();
    var batch = FirebaseFirestore.instance.batch();
    var writesInBatch = 0;
    var uploaded = 0;

    Future<void> commitIfNeeded({bool force = false}) async {
      if (writesInBatch == 0 || (!force && writesInBatch < 400)) return;
      await batch.commit();
      batch = FirebaseFirestore.instance.batch();
      writesInBatch = 0;
    }

    final lessonRows = await database.query('lessons');
    for (final row in lessonRows) {
      final syncId = row['sync_id'] as String?;
      if (syncId == null || !uploadChangeIds.contains(syncId)) continue;
      batch.set(root.collection('lessons').doc(syncId),
          _lessonPayload(row, deviceId));
      writesInBatch++;
      uploaded++;
      await commitIfNeeded();
    }
    final reviewRows = await database.query('review_sessions');
    for (final row in reviewRows) {
      final syncId = row['sync_id'] as String?;
      if (syncId == null || !uploadChangeIds.contains(syncId)) continue;
      final lesson = await database.query(
        'lessons',
        columns: ['sync_id'],
        where: 'lesson_id = ?',
        whereArgs: [row['lesson_id']],
        limit: 1,
      );
      if (lesson.isEmpty || lesson.first['sync_id'] == null) continue;
      batch.set(
        root.collection('reviews').doc(syncId),
        _reviewPayload(row, lesson.first['sync_id'] as String, deviceId),
      );
      writesInBatch++;
      uploaded++;
      await commitIfNeeded();
    }

    batch.set(root.collection('syncBatches').doc(preview.backupId), {
      'deviceId': deviceId,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'state': 'applied',
      'summary': {'received': received, 'uploaded': uploaded},
    });
    writesInBatch++;
    await commitIfNeeded(force: true);
    await database.update(
      'sync_backups',
      {'state': 'applied'},
      where: 'backup_id = ?',
      whereArgs: [preview.backupId],
    );
    await onApplied();
    return SyncApplyResult(received: received, uploaded: uploaded);
  }

  Future<void> _trimLocalBackups() async {
    final backups = await database.query(
      'sync_backups',
      columns: ['backup_id'],
      orderBy: 'created_at DESC',
    );
    for (final backup in backups.skip(_maxLocalBackups)) {
      await database.delete(
        'sync_backups',
        where: 'backup_id = ?',
        whereArgs: [backup['backup_id']],
      );
    }
  }

  Future<void> _applyRemoteLesson(Map<String, dynamic> data) async {
    final syncId = data['syncId'] as String;
    final existing = await database.query('lessons',
        where: 'sync_id = ?', whereArgs: [syncId], limit: 1);
    final values = {
      'sync_id': syncId,
      'name': (data['name'] as String? ?? 'درس بدون نام').trim(),
      'category': data['category'] as String?,
      'description': data['description'] as String?,
      'is_archived': data['isArchived'] == true ? 1 : 0,
      'created_at': _iso(data['createdAt']),
      'updated_at': _iso(data['updatedAt']),
      'deleted_at': data['deletedAt'] == null ? null : _iso(data['deletedAt']),
    };
    if (existing.isEmpty) {
      await database.insert('lessons', values,
          conflictAlgorithm: ConflictAlgorithm.ignore);
    } else {
      await database
          .update('lessons', values, where: 'sync_id = ?', whereArgs: [syncId]);
    }
  }

  Future<void> _applyRemoteReview(Map<String, dynamic> data) async {
    final syncId = data['syncId'] as String;
    final lessonSyncId = data['lessonSyncId'] as String?;
    if (lessonSyncId == null) return;
    final lesson = await database.query('lessons',
        where: 'sync_id = ?', whereArgs: [lessonSyncId], limit: 1);
    if (lesson.isEmpty) return;
    final existing = await database.query('review_sessions',
        where: 'sync_id = ?', whereArgs: [syncId], limit: 1);
    final values = {
      'sync_id': syncId,
      'lesson_id': lesson.first['lesson_id'],
      'start_time': _iso(data['startTime']),
      'end_time': _iso(data['endTime']),
      'duration_seconds': (data['durationSeconds'] as num?)?.toInt() ?? 0,
      'notes': data['title'] as String?,
      'created_at': _iso(data['createdAt']),
      'updated_at': _iso(data['updatedAt']),
      'deleted_at': data['deletedAt'] == null ? null : _iso(data['deletedAt']),
    };
    if (existing.isEmpty) {
      await database.insert('review_sessions', values,
          conflictAlgorithm: ConflictAlgorithm.ignore);
    } else {
      await database.update('review_sessions', values,
          where: 'sync_id = ?', whereArgs: [syncId]);
    }
  }

  Map<String, Object?> _lessonPayload(
          Map<String, Object?> row, String deviceId) =>
      {
        'name': row['name'],
        'category': row['category'],
        'description': row['description'],
        'isArchived': (row['is_archived'] as int? ?? 0) != 0,
        'createdAt': row['created_at'],
        'updatedAt': row['updated_at'],
        'deletedAt': row['deleted_at'],
        'sourceDeviceId': deviceId,
      };

  Map<String, Object?> _reviewPayload(
          Map<String, Object?> row, String lessonSyncId, String deviceId) =>
      {
        'lessonSyncId': lessonSyncId,
        'startTime': row['start_time'],
        'endTime': row['end_time'],
        'durationSeconds': row['duration_seconds'],
        'title': row['notes'],
        'createdAt': row['created_at'],
        'updatedAt': row['updated_at'],
        'deletedAt': row['deleted_at'],
        'sourceDeviceId': deviceId,
      };

  Future<String> _deviceId() async {
    final rows = await database.query('sync_meta',
        where: 'key = ?', whereArgs: ['device_id'], limit: 1);
    return rows.first['value'] as String;
  }

  DateTime _date(Object? value) =>
      DateTime.tryParse(_iso(value))?.toUtc() ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  String _iso(Object? value) {
    if (value is Timestamp) return value.toDate().toUtc().toIso8601String();
    if (value is DateTime) return value.toUtc().toIso8601String();
    return value as String? ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true).toIso8601String();
  }

  String _titleFor(SyncEntity entity, Map<Object?, Object?> data) {
    if (entity == SyncEntity.lesson) return data['name'] as String? ?? 'درس';
    return data['notes'] as String? ?? data['title'] as String? ?? 'جلسهٔ مرور';
  }

  String _authMessage(FirebaseAuthException exception) {
    return switch (exception.code) {
      'invalid-email' => 'نشانی ایمیل معتبر نیست.',
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' =>
        'ایمیل یا رمز عبور نادرست است.',
      'email-already-in-use' => 'این ایمیل قبلاً ثبت شده است.',
      'weak-password' => 'رمز عبور باید حداقل ۶ کاراکتر باشد.',
      _ => 'ورود انجام نشد: ${exception.message ?? exception.code}',
    };
  }
}
