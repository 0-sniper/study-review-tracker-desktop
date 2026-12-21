import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/config/sync_config.dart';
import '../../../shared/data/exceptions.dart';
import '../../../shared/models/review_session.dart';
import '../../../shared/utils/sync_utils.dart';
import '../../lessons/services/lesson_name_uniqueness.dart';
import '../../review/services/chain_rounds.dart';
import './sync_field_merge.dart';
import './sync_snapshot.dart';

/// The name applied to a received lesson whose title is missing.
const String kUnnamedRemoteLesson = 'درس بدون نام';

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
  const SyncApplyResult({
    required this.received,
    required this.uploaded,
    this.skipped = 0,
  });

  final int received;
  final int uploaded;

  /// Accepted remote records that could not be applied locally (for example a
  /// lesson whose name collides with a different local lesson). Counting these
  /// separately keeps the success message honest.
  final int skipped;
}

/// A restorable local snapshot taken before a sync was applied.
class SyncBackup {
  const SyncBackup({
    required this.backupId,
    required this.createdAt,
    required this.state,
    required this.lessonCount,
    required this.reviewCount,
  });

  final String backupId;
  final DateTime createdAt;
  final String state;
  final int lessonCount;
  final int reviewCount;
}

/// Runs off the UI isolate: serializing a full database snapshot is otherwise
/// long enough to drop frames on a large history.
String _encodeBackupPayload(Map<String, Object?> snapshot) =>
    encodeSyncSnapshot(
      lessons: (snapshot['lessons'] as List).cast<Map<String, Object?>>(),
      reviews: (snapshot['reviews'] as List).cast<Map<String, Object?>>(),
    );

/// Explicit, user-reviewed sync for Firestore. Local SQLite remains the
/// immediate source of truth; a complete local snapshot is saved before every
/// prepared sync batch and remote changes are not applied until confirmed.
class FirestoreSyncService {
  FirestoreSyncService({required this.database, required this.onApplied});

  static const _maxLocalBackups = 12;

  final Database database;
  final Future<void> Function() onApplied;

  /// Firebase is optional: with no initialized app every call here throws
  /// «No Firebase App», which escaped as an uncaught error the first time the
  /// sync dialog opened on a local-only build.
  static const String unavailableMessage =
      'همگام‌سازی در این نسخه فعال نیست؛ داده‌ها فقط روی همین دستگاه ذخیره می‌شوند.';

  // Short-circuit on the compile-time config: a local-only build must not
  // reach into the Firebase plugin at all, which is the path that used to
  // throw before the dialog painted.
  bool get isAvailable => SyncConfig.isConfigured && Firebase.apps.isNotEmpty;

  User? get user => isAvailable ? FirebaseAuth.instance.currentUser : null;
  bool get isSignedIn => user != null;

  Future<String?> signIn(String email, String password) async {
    if (!isAvailable) return unavailableMessage;
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (e, stackTrace) {
      // Not a credentials problem - a platform-channel/config/TLS failure.
      // Reported generically to the user but never silently discarded.
      debugPrint('Sign-in failed with a non-auth error: $e\n$stackTrace');
      return 'ورود انجام نشد. اتصال اینترنت و اطلاعات ورود را بررسی کنید.';
    }
  }

  Future<String?> register(String email, String password) async {
    if (!isAvailable) return unavailableMessage;
    try {
      final credential =
          await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final signedInUser = credential.user;
      if (signedInUser != null) {
        final nowIso = DateTime.now().toUtc().toIso8601String();
        await FirebaseFirestore.instance
            .collection('users')
            .doc(signedInUser.uid)
            .set(
          {
            'email': signedInUser.email,
            'createdAt': nowIso,
            'updatedAt': nowIso,
          },
          SetOptions(merge: true),
        );
      }
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (e, stackTrace) {
      debugPrint('Registration failed with a non-auth error: $e\n$stackTrace');
      return 'ساخت حساب انجام نشد. اتصال اینترنت را بررسی کنید.';
    }
  }

  Future<void> signOut() async {
    if (!isAvailable) return;
    await FirebaseAuth.instance.signOut();
  }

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
    if (error is ValidationException) return error.message;
    if (error is StateError) return error.message.toString();
    return 'همگام‌سازی انجام نشد. بعداً دوباره تلاش کنید.';
  }

  /// How far before the last applied sync an incremental read starts.
  ///
  /// A row written while the previous sync was reading can otherwise fall on
  /// the wrong side of the cursor: it exists remotely, that sync never saw it,
  /// and the next read would begin after it. One day of overlap removes that
  /// race without asking the server for much.
  static const Duration incrementalOverlap = Duration(days: 1);

  /// Beyond this age the reviews are read in full again. A database that has
  /// not synced for months has more to reconcile than a cursor should hide, and
  /// a full read is the one path that cannot miss a row.
  static const Duration maxIncrementalAge = Duration(days: 90);

  /// The `updatedAt` bound for the review read, or null to read everything.
  ///
  /// Only reviews are bounded. Lessons are few, and a lesson missing locally
  /// must always come back, so its read stays full. With no applied sync on
  /// record - a fresh install, or a database restored from an old backup whose
  /// sync history is gone - everything is read again.
  @visibleForTesting
  static DateTime? incrementalReadCursor({
    required DateTime? lastAppliedAt,
    required DateTime now,
  }) {
    if (lastAppliedAt == null) return null;
    final applied = lastAppliedAt.toUtc();
    final reference = now.toUtc();
    // A watermark in the future means the clock moved backwards; a cursor
    // derived from it would skip rows written since the real time.
    if (applied.isAfter(reference)) return null;
    if (reference.difference(applied) > maxIncrementalAge) return null;
    return applied.subtract(incrementalOverlap);
  }

  /// When this database last finished a sync, or null if it never did.
  Future<DateTime?> _lastAppliedSyncAt() async {
    final rows = await database.query(
      'sync_backups',
      columns: ['created_at'],
      where: 'state = ?',
      whereArgs: ['applied'],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DateTime.tryParse(rows.first['created_at'] as String? ?? '')
        ?.toUtc();
  }

  /// [lastAppliedSyncAt] for tests: the "newest applied sync only" rule is
  /// provable against the real table without Firebase.
  @visibleForTesting
  Future<DateTime?> lastAppliedSyncAtForTest() => _lastAppliedSyncAt();

  Future<SyncPreview> prepare() async {
    final signedInUser = user;
    if (signedInUser == null) {
      throw StateError('ابتدا وارد حساب Firebase شوید.');
    }

    final backupId = newSyncId();
    final now = DateTime.now().toUtc();
    // Rows written before sync ids existed (or by very old clients) would
    // otherwise be ignored forever - compare and upload both key on sync_id.
    // Minting ids here makes them first-class syncable rows.
    await _repairMissingSyncIds(now.toIso8601String());
    await purgeDeletedSyncBases();
    final lessons = await database.query('lessons');
    final reviews = await database.query('review_sessions');
    final payload = await compute(_encodeBackupPayload, <String, Object?>{
      'lessons': lessons,
      'reviews': reviews,
    });
    await database.insert('sync_backups', {
      'backup_id': backupId,
      'created_at': now.toIso8601String(),
      'state': 'prepared',
      'summary': jsonEncode({
        'lessons': lessons.length,
        'reviews': reviews.length,
      }),
      'payload': payload,
    });
    await _trimLocalBackups();

    final root =
        FirebaseFirestore.instance.collection('users').doc(signedInUser.uid);
    // Reviews are the collection that grows with history, so only they are
    // bounded: `updatedAt` is an ISO-8601 UTC string everywhere this app writes
    // it, which sorts chronologically as text, and the day of overlap above
    // absorbs the rare same-second formatting difference.
    final cursor = incrementalReadCursor(
      lastAppliedAt: await _lastAppliedSyncAt(),
      now: now,
    );
    final reviewsQuery = cursor == null
        ? root.collection('reviews')
        : root
            .collection('reviews')
            .where('updatedAt', isGreaterThan: cursor.toIso8601String());
    final snapshots = await Future.wait<QuerySnapshot<Map<String, dynamic>>>(
      [root.collection('lessons').get(), reviewsQuery.get()],
      // Without this, a failure in the second read is an unhandled async error.
      eagerError: true,
    );
    final remoteLessons = {
      for (final doc in snapshots[0].docs) doc.id: doc.data(),
    };
    final remoteReviews = {
      for (final doc in snapshots[1].docs) doc.id: doc.data(),
    };

    final lessonBases = await loadSyncBases(SyncEntity.lesson);
    final reviewBases = await loadSyncBases(SyncEntity.review);
    final changes = <SyncChange>[];
    _compareCollection(
      localRows: lessons,
      remoteRows: remoteLessons,
      entity: SyncEntity.lesson,
      changes: changes,
      baseBySyncId: lessonBases,
    );
    _compareCollection(
      // Conflict detection compares the lesson link too (a moved review used
      // to be invisible), so resolve local ids to sync ids first.
      localRows: _withLessonSyncIds(lessons, reviews),
      remoteRows: remoteReviews,
      entity: SyncEntity.review,
      changes: changes,
      baseBySyncId: reviewBases,
    );
    return SyncPreview(backupId: backupId, changes: changes, createdAt: now);
  }

  /// Copies of [reviews] with the lesson's sync id attached under
  /// `lessonSyncId`, matching the shape [_reviewPayload] uploads.
  List<Map<String, Object?>> _withLessonSyncIds(
    List<Map<String, Object?>> lessons,
    List<Map<String, Object?>> reviews,
  ) {
    final lessonSyncIdByLessonId = <int, String>{
      for (final row in lessons)
        if (row['lesson_id'] is int && row['sync_id'] is String)
          row['lesson_id'] as int: row['sync_id'] as String,
    };
    return [
      for (final row in reviews)
        {
          ...row,
          'lessonSyncId': lessonSyncIdByLessonId[row['lesson_id']],
        },
    ];
  }

  /// Mints sync ids for rows that lack one, so pre-sync-era data is uploaded
  /// instead of silently skipped. Returns the number of repaired rows.
  Future<int> _repairMissingSyncIds(String nowIso) async {
    var repaired = 0;
    const targets = {
      'lessons': 'lesson_id',
      'review_sessions': 'session_id',
    };
    for (final entry in targets.entries) {
      final missing = await database.query(
        entry.key,
        columns: [entry.value],
        where: 'sync_id IS NULL',
      );
      for (final row in missing) {
        await database.update(
          entry.key,
          {'sync_id': newSyncId(), 'updated_at': nowIso},
          where: '${entry.value} = ?',
          whereArgs: [row[entry.value]],
        );
        repaired++;
      }
    }
    return repaired;
  }

  /// The pure comparison step of [prepare], without Firebase or SQLite.
  ///
  /// Exposed so the conflict rules - which decide whether local data gets
  /// overwritten - can be tested directly.
  @visibleForTesting
  List<SyncChange> compareForTest({
    required List<Map<String, Object?>> localRows,
    required Map<String, Map<String, dynamic>> remoteRows,
    required SyncEntity entity,
    Map<String, Map<String, Object?>> baseBySyncId = const {},
  }) {
    final changes = <SyncChange>[];
    _compareCollection(
      localRows: localRows,
      remoteRows: remoteRows,
      entity: entity,
      changes: changes,
      baseBySyncId: baseBySyncId,
    );
    return changes;
  }

  /// Applies one remote record inside the caller's transaction, without
  /// Firebase. Exposed so malformed payloads can be proven to skip (return
  /// false) instead of throwing out of the shared apply transaction.
  @visibleForTesting
  Future<bool> applyRemoteLessonForTest(
    DatabaseExecutor txn,
    Map<String, dynamic> data,
  ) =>
      _applyRemoteLesson(txn, data);

  /// Same as [applyRemoteLessonForTest] for review sessions.
  @visibleForTesting
  Future<bool> applyRemoteReviewForTest(
    DatabaseExecutor txn,
    Map<String, dynamic> data,
  ) =>
      _applyRemoteReview(txn, data);

  void _compareCollection({
    required List<Map<String, Object?>> localRows,
    required Map<String, Map<String, dynamic>> remoteRows,
    required SyncEntity entity,
    required List<SyncChange> changes,
    Map<String, Map<String, Object?>> baseBySyncId = const {},
  }) {
    final localBySyncId = <String, Map<String, Object?>>{
      for (final row in localRows)
        if (row['sync_id'] is String) row['sync_id'] as String: row,
    };

    for (final entry in remoteRows.entries) {
      final local = localBySyncId.remove(entry.key);
      if (local == null) {
        changes.add(
          _remoteChange(
            entry.key,
            entity,
            entry.value,
            'رکورد جدید دریافت می‌شود',
          ),
        );
        continue;
      }
      final localTime = _dateOrNull(local['updated_at']);
      final remoteTime = _dateOrNull(entry.value['updatedAt']);
      final differs = entity == SyncEntity.lesson
          ? _hasLessonConflict(local, entry.value)
          : _hasReviewConflict(local, entry.value);
      if (!differs) continue;

      // A remote tombstone applied over a live local row is a deletion, so it
      // is described as one and always needs explicit approval - it used to be
      // presented as a routine "newer version received" and auto-accepted.
      final remoteDeletes =
          entry.value['deletedAt'] != null && local['deleted_at'] == null;

      // With the fields as they stood at the last successful sync, the two
      // sides can be compared per field: edits to different fields both
      // survive, and only a genuine same-field clash asks the person.
      final base = baseBySyncId[entry.key];
      if (base != null) {
        final merge = mergeSyncFields(
          base: base,
          local: _localFieldsOf(entity, local),
          remote: _remoteFieldsOf(entity, entry.value),
        );
        if (merge.outcome == SyncMergeOutcome.merged && !remoteDeletes) {
          changes.add(
            _remoteChange(
              entry.key,
              entity,
              {
                ...entry.value,
                ...merge.fields,
                // The merged row carries news for both devices, so it has to
                // be newer than either side or the next sync would undo it.
                'updatedAt': DateTime.now().toUtc().toIso8601String(),
              },
              'تغییرهای هر دو دستگاه با هم ترکیب می‌شود',
            ),
          );
          continue;
        }
        if (merge.outcome == SyncMergeOutcome.merged) {
          // Merging is for edits, not for disappearances: the other device's
          // unrelated edits are carried along, but the deletion still waits
          // for the person to approve it.
          changes.add(
            _remoteChange(
              entry.key,
              entity,
              {
                ...entry.value,
                ...merge.fields,
                'updatedAt': DateTime.now().toUtc().toIso8601String(),
              },
              'این مورد در دستگاه دیگری حذف شده است؛ '
              'حذف محلی فقط با تأیید شما انجام می‌شود',
              requiresExplicitApproval: true,
            ),
          );
          continue;
        }
        if (merge.outcome == SyncMergeOutcome.conflict) {
          changes.add(
            _remoteChange(
              entry.key,
              entity,
              entry.value,
              'تعارض هم‌زمان در ${_fieldLabels(entity, merge.conflictingFields)}؛ '
              'جایگزینی فقط با تأیید شما انجام می‌شود',
              requiresExplicitApproval: true,
            ),
          );
          continue;
        }
        // Unchanged against the baseline: the timestamps moved but the fields
        // did not, so there is nothing to transfer.
        if (merge.outcome == SyncMergeOutcome.unchanged) continue;
      }

      if (localTime == null || remoteTime == null) {
        // An unknown timestamp on either side is not evidence that the other
        // side is newer. Both used to collapse to epoch 0, which let the remote
        // copy silently overwrite local rows with a null updated_at.
        changes.add(
          _remoteChange(
            entry.key,
            entity,
            entry.value,
            'زمان آخرین تغییر مشخص نیست؛ جایگزینی فقط با تأیید شما انجام می‌شود',
            requiresExplicitApproval: true,
          ),
        );
      } else if (remoteTime.isAfter(localTime)) {
        changes.add(
          _remoteChange(
            entry.key,
            entity,
            entry.value,
            remoteDeletes
                ? 'این مورد در دستگاه دیگری حذف شده است؛ حذف محلی فقط با تأیید شما انجام می‌شود'
                : 'نسخهٔ جدیدتر دریافت می‌شود',
            requiresExplicitApproval: remoteDeletes,
          ),
        );
      } else if (localTime.isAfter(remoteTime)) {
        changes.add(
          _localChange(
            entry.key,
            entity,
            local,
            'نسخهٔ محلی جدیدتر ارسال می‌شود',
          ),
        );
      } else {
        // Equal timestamps with differing content: a genuine concurrent edit.
        // Reviews used to fall through here silently and diverge forever.
        changes.add(
          _remoteChange(
            entry.key,
            entity,
            entry.value,
            'تعارض هم‌زمان؛ نسخهٔ ابری فقط با تأیید شما جایگزین می‌شود',
            requiresExplicitApproval: true,
          ),
        );
      }
    }

    for (final entry in localBySyncId.entries) {
      changes.add(
        _localChange(
          entry.key,
          entity,
          entry.value,
          'رکورد محلی جدید ارسال می‌شود',
        ),
      );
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

  bool _hasReviewConflict(
    Map<String, Object?> local,
    Map<String, dynamic> remote,
  ) {
    return local['lessonSyncId'] != remote['lessonSyncId'] ||
        local['start_time'] != remote['startTime'] ||
        local['end_time'] != remote['endTime'] ||
        (local['duration_seconds'] as int? ?? 0) !=
            ((remote['durationSeconds'] as num?)?.toInt() ?? 0) ||
        ((local['counts_as_review'] as int? ?? 0) != 0) !=
            (remote['countsAsReview'] as bool? ?? false) ||
        local['quality'] != ((remote['quality'] as num?)?.toInt()) ||
        local['review_round'] != ((remote['reviewRound'] as num?)?.toInt()) ||
        // An older client omits the badge number: absence is "no opinion", not
        // a request to clear the local one (see _applyRemoteReview).
        (remote['queueReviewNo'] != null &&
            local['queue_review_no'] !=
                ((remote['queueReviewNo'] as num?)?.toInt())) ||
        // Provenance is additive on the same terms: an older client sends no
        // `source`, and its absence must not read as a local edit. When it is
        // present it has to be compared, or a review whose only change is how
        // it was recorded is treated as identical and never uploaded - the
        // other device then scores the synthetic queue credit as a sitting.
        (remote['source'] != null && local['source'] != remote['source']) ||
        local['notes'] != remote['title'] ||
        local['deleted_at'] != remote['deletedAt'];
  }

  static const String _syncBasePrefix = 'sync_base:';

  /// Remembers a record's fields as both devices now agree on them, so the
  /// next sync can tell which side moved which field.
  Future<void> saveSyncBase(
    SyncEntity entity,
    String syncId,
    Map<String, Object?> fields,
  ) async {
    await database.insert(
      'sync_meta',
      {
        'key': '$_syncBasePrefix${entity.name}:$syncId',
        'value': jsonEncode(fields),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// The merge baselines for one collection, keyed by sync id.
  Future<Map<String, Map<String, Object?>>> loadSyncBases(
    SyncEntity entity,
  ) async {
    final prefix = '$_syncBasePrefix${entity.name}:';
    final rows = await database.query(
      'sync_meta',
      where: 'key LIKE ?',
      whereArgs: ['$prefix%'],
    );
    final bases = <String, Map<String, Object?>>{};
    for (final row in rows) {
      final key = row['key'] as String?;
      final raw = row['value'] as String?;
      if (key == null || raw == null) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          bases[key.substring(prefix.length)] = decoded.cast<String, Object?>();
        }
      } catch (_) {
        // A corrupt baseline is no worse than none: the next sync replaces it.
      }
    }
    return bases;
  }

  /// Drops the merge baseline of every record that is deleted locally.
  ///
  /// A tombstone has no fields worth merging, and a baseline left behind would
  /// make a later re-created record look like an edit to the live one.
  Future<void> purgeDeletedSyncBases() async {
    const targets = [
      (entity: SyncEntity.lesson, table: 'lessons'),
      (entity: SyncEntity.review, table: 'review_sessions'),
    ];
    for (final target in targets) {
      final rows = await database.query(
        target.table,
        columns: ['sync_id'],
        where: 'deleted_at IS NOT NULL AND sync_id IS NOT NULL',
      );
      for (final row in rows) {
        final syncId = row['sync_id'] as String?;
        if (syncId == null) continue;
        await database.delete(
          'sync_meta',
          where: 'key = ?',
          whereArgs: ['$_syncBasePrefix${target.entity.name}:$syncId'],
        );
      }
    }
  }

  /// The fields a merge compares, under the names the cloud payload uses so a
  /// merged value can be written straight back into that payload.
  Map<String, Object?> _localFieldsOf(
    SyncEntity entity,
    Map<String, Object?> row, {
    String? lessonSyncId,
  }) =>
      entity == SyncEntity.lesson
          ? {
              'name': row['name'],
              'category': row['category'],
              'description': row['description'],
              'isArchived': (row['is_archived'] as int? ?? 0) != 0,
              'deletedAt': row['deleted_at'],
            }
          : {
              'lessonSyncId': lessonSyncId ?? row['lessonSyncId'],
              'startTime': row['start_time'],
              'endTime': row['end_time'],
              'durationSeconds': (row['duration_seconds'] as num?)?.toInt(),
              'countsAsReview': (row['counts_as_review'] as int? ?? 0) != 0,
              'quality': (row['quality'] as num?)?.toInt(),
              'reviewRound': (row['review_round'] as num?)?.toInt(),
              'queueReviewNo': (row['queue_review_no'] as num?)?.toInt(),
              'source': row['source'],
              'title': row['notes'],
              'deletedAt': row['deleted_at'],
            };

  Map<String, Object?> _remoteFieldsOf(
    SyncEntity entity,
    Map<String, dynamic> data,
  ) =>
      entity == SyncEntity.lesson
          ? {
              'name': data['name'],
              'category': data['category'],
              'description': data['description'],
              'isArchived': data['isArchived'] == true,
              'deletedAt': data['deletedAt'],
            }
          : {
              'lessonSyncId': data['lessonSyncId'],
              'startTime': data['startTime'],
              'endTime': data['endTime'],
              'durationSeconds': (data['durationSeconds'] as num?)?.toInt(),
              'countsAsReview': data['countsAsReview'] == true,
              'quality': (data['quality'] as num?)?.toInt(),
              'reviewRound': (data['reviewRound'] as num?)?.toInt(),
              'queueReviewNo': (data['queueReviewNo'] as num?)?.toInt(),
              'source': data['source'],
              'title': data['title'],
              'deletedAt': data['deletedAt'],
            };

  /// Persian names for the fields a conflict can name, so the summary says
  /// what was edited twice instead of "a record".
  String _fieldLabels(SyncEntity entity, List<String> fields) => fields
      .map((field) => _fieldLabelsByEntity[entity]?[field] ?? field)
      .join('، ');

  static const Map<SyncEntity, Map<String, String>> _fieldLabelsByEntity = {
    SyncEntity.lesson: {
      'name': 'نام',
      'category': 'دسته‌بندی',
      'description': 'توضیح',
      'isArchived': 'بایگانی',
      'deletedAt': 'حذف',
    },
    SyncEntity.review: {
      'lessonSyncId': 'درس',
      'startTime': 'زمان شروع',
      'endTime': 'زمان پایان',
      'durationSeconds': 'مدت',
      'countsAsReview': 'مرور بودن',
      'quality': 'کیفیت',
      'reviewRound': 'دور مرور',
      'queueReviewNo': 'شمارهٔ صف',
      'source': 'منبع ثبت',
      'title': 'عنوان',
      'deletedAt': 'حذف',
    },
  };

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
    SyncPreview preview,
    Set<String> acceptedChangeIds,
  ) async {
    final signedInUser = user;
    if (signedInUser == null) {
      throw StateError('جلسهٔ ورود منقضی شده است. دوباره وارد شوید.');
    }

    var received = 0;
    var skipped = 0;
    final appliedBases =
        <({SyncEntity entity, String id, Map<String, dynamic> data})>[];
    // One transaction for all local writes: a failure part-way through used to
    // leave the database half-updated with no rollback and no way back.
    await database.transaction((txn) async {
      for (final change in preview.changes) {
        if (change.direction != SyncDirection.receive ||
            !acceptedChangeIds.contains(change.id)) {
          continue;
        }
        if (change.remoteData == null) continue;
        final applied = change.entity == SyncEntity.lesson
            ? await _applyRemoteLesson(txn, change.remoteData!)
            : await _applyRemoteReview(txn, change.remoteData!);
        if (applied) {
          received++;
          final appliedBase = (
            entity: change.entity,
            id: change.id,
            data: change.remoteData!,
          );
          appliedBases.add(appliedBase);
        } else {
          skipped++;
        }
      }
    });

    // Both devices now hold these values, so they are the baseline the next
    // sync attributes field edits against.
    for (final applied in appliedBases) {
      await saveSyncBase(
        applied.entity,
        applied.id,
        _remoteFieldsOf(applied.entity, applied.data),
      );
    }
    // An approved deletion leaves nothing to merge against.
    await purgeDeletedSyncBases();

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

    if (uploadChangeIds.isNotEmpty) {
      final lessonRows = await database.query(
        'lessons',
        where: 'sync_id IS NOT NULL',
      );
      final lessonSyncIdByLessonId = <int, String>{
        for (final row in lessonRows)
          if (row['lesson_id'] is int && row['sync_id'] is String)
            row['lesson_id'] as int: row['sync_id'] as String,
      };
      for (final row in lessonRows) {
        final syncId = row['sync_id'] as String?;
        if (syncId == null || !uploadChangeIds.contains(syncId)) continue;
        batch.set(
          root.collection('lessons').doc(syncId),
          _lessonPayload(row, deviceId),
        );
        await saveSyncBase(
          SyncEntity.lesson,
          syncId,
          _localFieldsOf(SyncEntity.lesson, row),
        );
        writesInBatch++;
        uploaded++;
        await commitIfNeeded();
      }

      final reviewRows = await database.query(
        'review_sessions',
        where: 'sync_id IS NOT NULL',
      );
      for (final row in reviewRows) {
        final syncId = row['sync_id'] as String?;
        if (syncId == null || !uploadChangeIds.contains(syncId)) continue;
        // Resolved from the map built above - this used to be one extra query
        // per review row.
        final lessonSyncId = lessonSyncIdByLessonId[row['lesson_id']];
        if (lessonSyncId == null) continue;
        batch.set(
          root.collection('reviews').doc(syncId),
          _reviewPayload(row, lessonSyncId, deviceId),
        );
        await saveSyncBase(
          SyncEntity.review,
          syncId,
          _localFieldsOf(
            SyncEntity.review,
            row,
            lessonSyncId: lessonSyncId,
          ),
        );
        writesInBatch++;
        uploaded++;
        await commitIfNeeded();
      }
    }

    batch.set(root.collection('syncBatches').doc(preview.backupId), {
      'deviceId': deviceId,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'state': 'applied',
      'summary': {
        'received': received,
        'uploaded': uploaded,
        'skipped': skipped,
      },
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
    return SyncApplyResult(
      received: received,
      uploaded: uploaded,
      skipped: skipped,
    );
  }

  /// Lists the local snapshots available to [restoreBackup], newest first.
  Future<List<SyncBackup>> localBackups() async {
    final rows = await database.query(
      'sync_backups',
      columns: ['backup_id', 'created_at', 'state', 'summary'],
      orderBy: 'created_at DESC',
    );
    return rows.map((row) {
      var lessonCount = 0;
      var reviewCount = 0;
      try {
        final summary = jsonDecode(
          row['summary'] as String? ?? '{}',
        ) as Map<String, Object?>;
        lessonCount = (summary['lessons'] as num?)?.toInt() ?? 0;
        reviewCount = (summary['reviews'] as num?)?.toInt() ?? 0;
      } on FormatException catch (e) {
        debugPrint('Skipping unreadable backup summary: $e');
      }
      return SyncBackup(
        backupId: row['backup_id'] as String,
        createdAt: _date(row['created_at']).toLocal(),
        state: row['state'] as String? ?? 'unknown',
        lessonCount: lessonCount,
        reviewCount: reviewCount,
      );
    }).toList();
  }

  /// Restores a snapshot taken by [prepare], replacing the current lessons and
  /// review sessions. The UI promised this was possible; until now nothing
  /// could actually read a backup payload back.
  Future<void> restoreBackup(String backupId) async {
    final rows = await database.query(
      'sync_backups',
      columns: ['payload'],
      where: 'backup_id = ?',
      whereArgs: [backupId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('این پشتیبان پیدا نشد.');
    }

    // Validated before the first destructive step: a payload this build cannot
    // restore exactly - corrupt, foreign, newer, naming a column it does not
    // have, or missing a lesson a review points at - leaves the database
    // untouched instead of half-replaced.
    final snapshot = decodeSyncSnapshot(rows.first['payload'] as String? ?? '');
    final lessons = snapshot.lessons;
    final reviews = snapshot.reviews;

    // Snapshot what this restore is about to replace. The restore is
    // destructive, and before this the window could only warn that it was
    // irreversible; now the replaced state lands in the same list and undoing
    // it is the same restore action. Written before the transaction, so a
    // snapshot that cannot be saved aborts the restore with the data intact.
    await _snapshotCurrentData();

    await database.transaction((txn) async {
      await txn.delete('review_sessions');
      await txn.delete('lessons');
      for (final lesson in lessons) {
        await txn.insert('lessons', Map<String, Object?>.from(lesson));
      }
      for (final review in reviews) {
        await txn.insert('review_sessions', Map<String, Object?>.from(review));
      }
      // The merge baselines describe the rows that were just replaced. Keeping
      // them would let the next sync read the restored values as fresh local
      // edits and push them over the cloud without asking, on the strength of
      // an agreement about data that no longer exists.
      await txn.delete(
        'sync_meta',
        where: 'key LIKE ?',
        whereArgs: ['$_syncBasePrefix%'],
      );
    });
    await onApplied();
  }

  /// Writes the current lessons and reviews as a local snapshot tagged
  /// `pre-restore`, so data replaced by [restoreBackup] can be brought back
  /// from [localBackups].
  Future<void> _snapshotCurrentData() async {
    final lessons = await database.query('lessons');
    final reviews = await database.query('review_sessions');
    final payload = await compute(_encodeBackupPayload, <String, Object?>{
      'lessons': lessons,
      'reviews': reviews,
    });
    await database.insert('sync_backups', {
      'backup_id': newSyncId(),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'state': 'pre-restore',
      'summary': jsonEncode({
        'lessons': lessons.length,
        'reviews': reviews.length,
      }),
      'payload': payload,
    });
    await _trimLocalBackups();
  }

  Future<void> _trimLocalBackups() async {
    final backups = await database.query(
      'sync_backups',
      columns: ['backup_id'],
      orderBy: 'created_at DESC',
    );
    final stale =
        backups.skip(_maxLocalBackups).map((row) => row['backup_id']).toList();
    if (stale.isEmpty) return;
    // A single statement instead of one DELETE per excess backup.
    final placeholders = List.filled(stale.length, '?').join(', ');
    await database.delete(
      'sync_backups',
      where: 'backup_id IN ($placeholders)',
      whereArgs: stale,
    );
  }

  /// Returns false when the record was recognised but could not be stored, so
  /// the caller does not report it as received. Malformed fields are skipped
  /// per record: one bad remote row used to throw a TypeError out of the
  /// shared apply transaction and roll back every other received row with it.
  Future<bool> _applyRemoteLesson(
    DatabaseExecutor txn,
    Map<String, dynamic> data,
  ) async {
    final syncId = data['syncId'];
    if (syncId is! String || syncId.isEmpty) {
      debugPrint('Skipping remote lesson: missing syncId');
      return false;
    }
    final existing = await txn.query(
      'lessons',
      columns: ['lesson_id'],
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    // The name the check below compares and the name `values` stores are the
    // same string, produced by the one rule the editor applies (trimmed,
    // non-empty, inside the ceiling). Substituting the fallback or cutting the
    // title only inside `values` made the stored name differ from the name
    // that was checked - blank titles collided with [kUnnamedRemoteLesson]
    // already on disk, and long ones landed uneditable.
    final name = normalizeLessonName(
      data['name'] is String ? data['name'] as String : null,
      kUnnamedRemoteLesson,
    );
    final rawCategory = data['category'];
    final rawDescription = data['description'];
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final values = {
      'sync_id': syncId,
      'name': name,
      'category': rawCategory is String ? rawCategory : null,
      'description': rawDescription is String ? rawDescription : null,
      'is_archived': data['isArchived'] == true ? 1 : 0,
      'created_at': _isoOrNull(data['createdAt']) ?? nowIso,
      'updated_at': _isoOrNull(data['updatedAt']) ?? nowIso,
      'deleted_at':
          data['deletedAt'] == null ? null : _isoOrNull(data['deletedAt']),
    };

    // lessons.name is COLLATE NOCASE UNIQUE. A remote lesson whose name
    // collides with a *different* local lesson cannot be stored under that
    // name; suffixing keeps the record instead of silently discarding it.
    final collision = await txn.query(
      'lessons',
      columns: ['lesson_id'],
      where: 'name = ? COLLATE NOCASE AND sync_id IS NOT ?',
      whereArgs: [name, syncId],
      limit: 1,
    );
    if (collision.isNotEmpty) {
      values['name'] = await uniqueLessonName(txn, name, syncId);
    }

    try {
      if (existing.isEmpty) {
        await txn.insert('lessons', values);
      } else {
        await txn.update(
          'lessons',
          values,
          where: 'sync_id = ?',
          whereArgs: [syncId],
        );
      }
      return true;
    } on DatabaseException catch (e) {
      debugPrint('Could not apply remote lesson $syncId: $e');
      return false;
    }
  }

  Future<bool> _applyRemoteReview(
    DatabaseExecutor txn,
    Map<String, dynamic> data,
  ) async {
    final syncId = data['syncId'];
    if (syncId is! String || syncId.isEmpty) {
      debugPrint('Skipping remote review: missing syncId');
      return false;
    }
    final lessonSyncId = data['lessonSyncId'];
    if (lessonSyncId is! String || lessonSyncId.isEmpty) {
      debugPrint('Skipping remote review $syncId: no lessonSyncId');
      return false;
    }
    final lesson = await txn.query(
      'lessons',
      columns: ['lesson_id'],
      where: 'sync_id = ?',
      whereArgs: [lessonSyncId],
      limit: 1,
    );
    if (lesson.isEmpty) {
      // Its lesson has not been received yet; the next sync will pick it up.
      debugPrint('Skipping remote review $syncId: lesson $lessonSyncId absent');
      return false;
    }
    final existing = await txn.query(
      'review_sessions',
      columns: ['session_id', 'queue_review_no', 'source'],
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    // Same additive contract as the round: an older client's document has no
    // badge number, and writing that absence through would strip the number -
    // and the history badge - from a row the queue already recorded.
    final rawQueueReviewNo = (data['queueReviewNo'] as num?)?.toInt();
    final remoteQueueReviewNo =
        rawQueueReviewNo != null && rawQueueReviewNo >= 1
            ? rawQueueReviewNo
            : null;
    // A rating or round outside the range the editor accepts (another client
    // writing a corrupt or hand-edited document) is stored as unknown, never
    // as a link the replay and the history badge would show as real.
    final remoteQuality = (data['quality'] as num?)?.toInt();
    final remoteRound = (data['reviewRound'] as num?)?.toInt();
    final localQueueReviewNo =
        existing.isEmpty ? null : (existing.first['queue_review_no'] as int?);
    // Provenance follows the badge number's contract exactly: an older client
    // has no `source`, and writing that absence through would relabel this
    // device's measured sitting as unknown.
    final remoteSource =
        SessionSource.fromDb(data['source'] as String?)?.dbValue;
    final localSource =
        existing.isEmpty ? null : (existing.first['source'] as String?);
    final rawDuration = data['durationSeconds'];
    final rawTitle = data['title'];
    final rawNotes = data['notes'];
    // Start/end are the row's identity for dedup, bucketing, and the plan -
    // a review without parseable times is unusable, so skip it instead of
    // storing a 1970 epoch that would surface as ancient history.
    final startTime = _isoOrNull(data['startTime']);
    final endTime = _isoOrNull(data['endTime']);
    if (startTime == null || endTime == null) {
      debugPrint('Skipping remote review $syncId: unparseable start/end time');
      return false;
    }
    // A row whose end is not after its start (a hand-edited CSV from an older
    // client, or a broken writer) cannot be trusted: the completion timestamp
    // feeds the FSRS replay and the learning velocity. Skip it like the CSV
    // importer and the backup restore do, instead of storing an inverted
    // sitting on this device too.
    if (!DateTime.parse(endTime).isAfter(DateTime.parse(startTime))) {
      debugPrint('Skipping remote review $syncId: end time is not after start');
      return false;
    }
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final values = {
      'sync_id': syncId,
      'lesson_id': lesson.first['lesson_id'],
      'start_time': startTime,
      'end_time': endTime,
      'duration_seconds': rawDuration is num ? rawDuration.toInt() : 0,
      'counts_as_review': data['countsAsReview'] == true ? 1 : 0,
      // Nullable and additive: rows written by older clients simply carry
      // null here, which every read path already treats as "unrated".
      'quality': isValidQuality(remoteQuality) ? remoteQuality : null,
      // Same additive contract: older rows have no chain link yet and get
      // one from the backfill/assign rules on read.
      'review_round': isValidReviewRound(remoteRound) ? remoteRound : null,
      'queue_review_no': remoteQueueReviewNo ?? localQueueReviewNo,
      'source': remoteSource ?? localSource,
      'notes': rawTitle is String
          ? rawTitle
          : (rawNotes is String ? rawNotes : null),
      'created_at': _isoOrNull(data['createdAt']) ?? nowIso,
      'updated_at': _isoOrNull(data['updatedAt']) ?? nowIso,
      'deleted_at':
          data['deletedAt'] == null ? null : _isoOrNull(data['deletedAt']),
    };
    try {
      if (existing.isEmpty) {
        await txn.insert('review_sessions', values);
      } else {
        await txn.update(
          'review_sessions',
          values,
          where: 'sync_id = ?',
          whereArgs: [syncId],
        );
      }
      return true;
    } on DatabaseException catch (e) {
      debugPrint('Could not apply remote review $syncId: $e');
      return false;
    }
  }

  Map<String, Object?> _lessonPayload(
    Map<String, Object?> row,
    String deviceId,
  ) =>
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
    Map<String, Object?> row,
    String lessonSyncId,
    String deviceId,
  ) =>
      {
        'lessonSyncId': lessonSyncId,
        'startTime': row['start_time'],
        'endTime': row['end_time'],
        'durationSeconds': row['duration_seconds'],
        'countsAsReview': (row['counts_as_review'] as int? ?? 0) != 0,
        'quality': row['quality'],
        'reviewRound': row['review_round'],
        'queueReviewNo': row['queue_review_no'],
        'source': row['source'],
        'title': row['notes'],
        'createdAt': row['created_at'],
        'updatedAt': row['updated_at'],
        'deletedAt': row['deleted_at'],
        'sourceDeviceId': deviceId,
      };

  Future<String> _deviceId() async {
    final rows = await database.query(
      'sync_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['device_id'],
      limit: 1,
    );
    if (rows.isEmpty) {
      // rows.first would throw a raw English "Bad state: No element" here.
      final deviceId = newSyncId();
      await database.insert(
        'sync_meta',
        {
          'key': 'device_id',
          'value': deviceId,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return deviceId;
    }
    return rows.first['value'] as String;
  }

  DateTime _date(Object? value) =>
      _dateOrNull(value) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  /// Null for a missing or unparseable timestamp, so callers can tell "older"
  /// apart from "unknown". Collapsing both to epoch 0 made the remote copy win
  /// unconditionally over any local row with a null updated_at.
  DateTime? _dateOrNull(Object? value) {
    if (value == null) return null;
    if (value is Timestamp) return value.toDate().toUtc();
    if (value is DateTime) return value.toUtc();
    if (value is! String) return null;
    return DateTime.tryParse(value)?.toUtc();
  }

  /// Null for missing or unparseable values, so callers can skip the record
  /// instead of storing a 1970 epoch that would surface as ancient history.
  String? _isoOrNull(Object? value) {
    if (value is Timestamp) return value.toDate().toUtc().toIso8601String();
    if (value is DateTime) return value.toUtc().toIso8601String();
    if (value is String) {
      return DateTime.tryParse(value)?.toUtc().toIso8601String();
    }
    return null;
  }

  String _titleFor(SyncEntity entity, Map<Object?, Object?> data) {
    if (entity == SyncEntity.lesson) {
      final name = data['name'];
      return name is String ? name : 'درس';
    }
    final notes = data['notes'];
    if (notes is String) return notes;
    final title = data['title'];
    if (title is String) return title;
    return 'جلسهٔ مرور';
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
