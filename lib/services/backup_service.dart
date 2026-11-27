/// Full-fidelity JSON backup: every lesson and session with the columns the
/// CSV export drops (sync ids, flags, ratings, chain rounds, tombstones).
///
/// Unlike the `sync_backups` rows - which live inside the same SQLite file
/// they back up - this file is saved off-device by the user, so a lost or
/// corrupt database does not take its own rescue copy with it. The same
/// format imports back (merge by sync id, newer `updated_at` wins), which
/// makes it a device-migration path as well.
///
/// Pure encode/decode/preview/apply halves are `@visibleForTesting` and run
/// through `compute`, so only primitives cross the isolate boundary.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:sqflite/sqflite.dart';

import '../data/exceptions.dart';
import '../models/lesson.dart';
import '../models/review_session.dart';
import '../utils/sync_utils.dart';

const String backupFormatTag = 'study-review-tracker-backup';

/// The backup format this build writes.
///
/// v2 adds the session's `source` (timed sitting vs queue check-off). A v1
/// file still imports: the field decodes to null (unknown), which is exactly
/// what a v1 row knew. The version gate below is a *range*, not an equality -
/// it used to require the exact number, so every format bump silently made
/// the user's own older backups unimportable.
const int backupFormatVersion = 2;

/// The oldest format this build can still read.
const int backupFormatMinSupported = 1;

/// Validated backup contents: camelCase maps in the same shape the sync
/// payloads use, plus the lesson link sessions resolve through on import.
class BackupContents {
  const BackupContents({
    required this.lessons,
    required this.reviews,
    required this.skippedEntries,
  });

  final List<Map<String, Object?>> lessons;
  final List<Map<String, Object?>> reviews;

  /// Entries dropped while decoding (missing sync id, wrong shape).
  final int skippedEntries;
}

/// What a preview/apply run found, in Persian-ready counts.
class BackupApplyResult {
  const BackupApplyResult({
    this.lessonsAdded = 0,
    this.lessonsUpdated = 0,
    this.sessionsAdded = 0,
    this.sessionsUpdated = 0,
    this.skipped = 0,
  });

  final int lessonsAdded;
  final int lessonsUpdated;
  final int sessionsAdded;
  final int sessionsUpdated;
  final int skipped;

  bool get isEmpty =>
      lessonsAdded == 0 &&
      lessonsUpdated == 0 &&
      sessionsAdded == 0 &&
      sessionsUpdated == 0;
}

class BackupService {
  const BackupService();

  /// Shows a save dialog and writes the full backup. Returns true if saved.
  Future<bool> exportBackupFile({
    required List<Lesson> lessons,
    required List<ReviewSession> sessions,
    required Map<int, String> lessonSyncIdByLessonId,
  }) async {
    final bytes = await compute(
      _encodeBackupBytes,
      _encodeInput(lessons, sessions, lessonSyncIdByLessonId),
    );
    final location = await getSaveLocation(
      suggestedName: 'study-review-tracker-backup.json',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'پشتیبان JSON', extensions: ['json']),
      ],
    );
    if (location == null) return false;
    final file = XFile.fromData(
      bytes,
      mimeType: 'application/json',
      name: 'study-review-tracker-backup.json',
    );
    await file.saveTo(location.path);
    return true;
  }

  /// Reads and validates a backup file's text. Throws [ValidationException]
  /// (Persian, presentable) on any structural problem. Runs on the calling
  /// isolate on purpose: the failure value is a custom exception, which does
  /// not survive a `compute` hop (only the byte-building half above does).
  Future<BackupContents> decodeBackupText(String text) async =>
      _decodeBackup(text);

  /// Counts what [applyBackup] would do, without writing anything.
  Future<BackupApplyResult> previewBackup(
    DatabaseExecutor db,
    BackupContents contents,
  ) async =>
      _planBackup(db, contents, apply: false);

  /// Merges the backup in one transaction: inserts missing rows, updates
  /// stored rows only when the incoming `updated_at` is newer (lexicographic
  /// ISO-UTC comparison - the same format every writer uses), and skips rows
  /// whose lesson is absent on both sides.
  Future<BackupApplyResult> applyBackup(
    DatabaseExecutor db,
    BackupContents contents,
  ) async {
    if (db is Database) {
      return db.transaction((txn) => _planBackup(txn, contents, apply: true));
    }
    return _planBackup(db, contents, apply: true);
  }

  /// Builds lesson maps from live models. Exposed for tests.
  @visibleForTesting
  static Map<String, Object?> lessonBackupMapForTest(Lesson lesson) =>
      _lessonBackupMap(lesson);

  /// Builds a session map from a live model. Exposed for tests.
  @visibleForTesting
  static Map<String, Object?> reviewBackupMapForTest(
    ReviewSession session,
    String? lessonSyncId,
  ) =>
      _reviewBackupMap(session, lessonSyncId);

  /// The exact JSON the save dialog would write, without the dialog. Lets a
  /// test prove that an archived lesson and its sessions survive the round
  /// trip, which is the case the export wiring used to get wrong.
  @visibleForTesting
  static Uint8List encodeBackupForTest({
    required List<Lesson> lessons,
    required List<ReviewSession> sessions,
    required Map<int, String> lessonSyncIdByLessonId,
  }) =>
      _encodeBackupBytes(
        _encodeInput(lessons, sessions, lessonSyncIdByLessonId),
      );
}

_BackupEncodeInput _encodeInput(
  List<Lesson> lessons,
  List<ReviewSession> sessions,
  Map<int, String> lessonSyncIdByLessonId,
) =>
    _BackupEncodeInput(
      lessons: [for (final l in lessons) _lessonBackupMap(l)],
      reviews: [
        for (final s in sessions)
          _reviewBackupMap(s, lessonSyncIdByLessonId[s.lessonId]),
      ],
    );

Map<String, Object?> _lessonBackupMap(Lesson lesson) => {
      'syncId': lesson.syncId,
      'name': lesson.name,
      'category': lesson.category,
      'description': lesson.description,
      'isArchived': lesson.isArchived,
      'createdAt': lesson.createdAt,
      'updatedAt': lesson.updatedAt ?? lesson.createdAt,
      'deletedAt': lesson.deletedAt,
    };

Map<String, Object?> _reviewBackupMap(
  ReviewSession session,
  String? lessonSyncId,
) =>
    {
      'syncId': session.syncId,
      'lessonSyncId': lessonSyncId,
      'startTime': session.startTime,
      'endTime': session.endTime,
      'durationSeconds': session.durationSeconds,
      'countsAsReview': session.countsAsReview,
      'quality': session.quality,
      'reviewRound': session.reviewRound,
      'queueReviewNo': session.queueReviewNo,
      'source': session.source?.dbValue,
      'title': session.notes,
      'createdAt': session.createdAt,
      'updatedAt': session.updatedAt ?? session.createdAt,
      'deletedAt': session.deletedAt,
    };

class _BackupEncodeInput {
  const _BackupEncodeInput({required this.lessons, required this.reviews});

  final List<Map<String, Object?>> lessons;
  final List<Map<String, Object?>> reviews;
}

Uint8List _encodeBackupBytes(_BackupEncodeInput input) {
  final text = jsonEncode({
    'format': backupFormatTag,
    'version': backupFormatVersion,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'lessons': input.lessons,
    'reviews': input.reviews,
  });
  return Uint8List.fromList(utf8.encode(text));
}

BackupContents _decodeBackup(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    throw const ValidationException('فایل پشتیبان خراب است.');
  }
  if (decoded is! Map<String, Object?>) {
    throw const ValidationException('فایل پشتیبان معتبر نیست.');
  }
  if (decoded['format'] != backupFormatTag) {
    throw const ValidationException('این فایل، پشتیبان این نرم‌افزار نیست.');
  }
  final version = decoded['version'];
  if (version is! int || version < backupFormatMinSupported) {
    throw const ValidationException(
      'نسخهٔ این پشتیبان پشتیبانی نمی‌شود.',
    );
  }
  if (version > backupFormatVersion) {
    throw const ValidationException(
      'این پشتیبان با نسخهٔ جدیدتری از برنامه ساخته شده است. '
      'برنامه را به‌روزرسانی کنید و دوباره تلاش کنید.',
    );
  }
  var skipped = 0;
  List<Map<String, Object?>> entries(Object? list) {
    if (list is! List) return const [];
    final out = <Map<String, Object?>>[];
    for (final entry in list) {
      if (entry is Map<String, Object?> &&
          (entry['syncId'] as String?)?.isNotEmpty == true) {
        out.add(entry);
      } else {
        skipped++;
      }
    }
    return out;
  }

  return BackupContents(
    lessons: entries(decoded['lessons']),
    reviews: entries(decoded['reviews']),
    skippedEntries: skipped,
  );
}

/// Newer incoming `updated_at` wins; a null stored timestamp always loses
/// (legacy rows predate every backup).
bool _incomingIsNewer(Object? incoming, Object? stored) {
  if (incoming is! String || incoming.isEmpty) return false;
  if (stored is! String || stored.isEmpty) return true;
  return incoming.compareTo(stored) > 0;
}

Future<BackupApplyResult> _planBackup(
  DatabaseExecutor db,
  BackupContents contents, {
  required bool apply,
}) async {
  var lessonsAdded = 0;
  var lessonsUpdated = 0;
  var sessionsAdded = 0;
  var sessionsUpdated = 0;
  var skipped = contents.skippedEntries;
  // Lessons this run would insert. In preview nothing is written, so the
  // id map below cannot resolve them - this set lets their sessions still
  // count as addable instead of "missing lesson".
  final pendingLessonSyncIds = <String>{};

  Future<void> write(
    String table,
    Map<String, Object?> values,
    String where,
    List<Object?> whereArgs,
    bool exists,
    bool newer,
  ) async {
    if (!apply) return;
    if (exists) {
      if (newer) {
        await db.update(table, values, where: where, whereArgs: whereArgs);
      }
    } else {
      await db.insert(table, {
        ...values,
        'sync_id': values['sync_id'] ?? newSyncId(),
      });
    }
  }

  for (final lesson in contents.lessons) {
    final syncId = lesson['syncId'] as String;
    final existing = await db.query(
      'lessons',
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    final rawName = lesson['name'];
    var name = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : 'درس بدون نام';
    // lessons.name is NOCASE UNIQUE, and a title from the backup may already
    // belong to a different local lesson. This has to hold for an update as
    // well: writing the raw title there made the index throw inside the apply
    // transaction, which rolled back the entire restore. Suffix instead, so
    // the record survives; the row's own sync id is excluded because a row
    // keeping its title is not a collision with itself.
    final collision = await db.query(
      'lessons',
      columns: ['lesson_id'],
      where: 'name = ? COLLATE NOCASE AND sync_id IS NOT ?',
      whereArgs: [name, syncId],
      limit: 1,
    );
    if (collision.isNotEmpty) {
      name = await _uniqueLessonName(db, name, syncId);
    }
    if (existing.isEmpty) {
      pendingLessonSyncIds.add(syncId);
      final values = {
        'sync_id': syncId,
        'name': name,
        'category': lesson['category'] is String ? lesson['category'] : null,
        'description':
            lesson['description'] is String ? lesson['description'] : null,
        'is_archived': lesson['isArchived'] == true ? 1 : 0,
        'created_at': lesson['createdAt'] is String
            ? lesson['createdAt']
            : DateTime.now().toUtc().toIso8601String(),
        'updated_at': lesson['updatedAt'] is String
            ? lesson['updatedAt']
            : DateTime.now().toUtc().toIso8601String(),
        'deleted_at':
            lesson['deletedAt'] is String ? lesson['deletedAt'] : null,
      };
      lessonsAdded++;
      await write(
        'lessons',
        values,
        'sync_id = ?',
        [syncId],
        false,
        false,
      );
    } else {
      final newer = _incomingIsNewer(
        lesson['updatedAt'],
        existing.first['updated_at'],
      );
      if (newer) {
        lessonsUpdated++;
        await write(
          'lessons',
          {
            'sync_id': syncId,
            'name': name,
            'category':
                lesson['category'] is String ? lesson['category'] : null,
            'description':
                lesson['description'] is String ? lesson['description'] : null,
            'is_archived': lesson['isArchived'] == true ? 1 : 0,
            'updated_at': lesson['updatedAt'],
            'deleted_at':
                lesson['deletedAt'] is String ? lesson['deletedAt'] : null,
          },
          'sync_id = ?',
          [syncId],
          true,
          true,
        );
      }
    }
  }

  final lessonRows = await db.query(
    'lessons',
    columns: [
      'lesson_id',
      'sync_id',
    ],
  );
  final lessonIdBySyncId = <String, int>{
    for (final row in lessonRows)
      if (row['sync_id'] is String && row['lesson_id'] is int)
        row['sync_id'] as String: row['lesson_id'] as int,
  };

  for (final review in contents.reviews) {
    final syncId = review['syncId'] as String;
    final lessonSyncId = review['lessonSyncId'];
    // -1 marks a lesson this same run inserts: resolvable for counting in
    // preview, and always replaced by the real id in apply (the map above
    // is built after the lesson writes).
    final lessonId = lessonSyncId is String
        ? lessonIdBySyncId[lessonSyncId] ??
            (pendingLessonSyncIds.contains(lessonSyncId) ? -1 : null)
        : null;
    if (lessonId == null) {
      skipped++;
      continue;
    }
    final startTime = review['startTime'];
    final endTime = review['endTime'];
    if (startTime is! String ||
        DateTime.tryParse(startTime) == null ||
        endTime is! String ||
        DateTime.tryParse(endTime) == null) {
      skipped++;
      continue;
    }
    final existing = await db.query(
      'review_sessions',
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    final values = {
      'sync_id': syncId,
      'lesson_id': lessonId,
      'start_time': startTime,
      'end_time': endTime,
      'duration_seconds': (review['durationSeconds'] as num?)?.toInt() ?? 0,
      'counts_as_review': review['countsAsReview'] == true ? 1 : 0,
      'quality': (review['quality'] as num?)?.toInt(),
      'review_round': (review['reviewRound'] as num?)?.toInt(),
      'queue_review_no': (review['queueReviewNo'] as num?)?.toInt(),
      // A v1 backup has no `source`; the session's provenance is then simply
      // unknown, which `SessionSource.fromDb(null)` returns as null.
      'source': SessionSource.fromDb(review['source'] as String?)?.dbValue,
      'notes': review['title'] is String ? review['title'] : null,
      'created_at': review['createdAt'] is String
          ? review['createdAt']
          : DateTime.now().toUtc().toIso8601String(),
      'updated_at': review['updatedAt'] is String
          ? review['updatedAt']
          : DateTime.now().toUtc().toIso8601String(),
      'deleted_at': review['deletedAt'] is String ? review['deletedAt'] : null,
    };
    if (existing.isEmpty) {
      sessionsAdded++;
      await write(
        'review_sessions',
        values,
        'sync_id = ?',
        [syncId],
        false,
        false,
      );
    } else if (_incomingIsNewer(
      review['updatedAt'],
      existing.first['updated_at'],
    )) {
      sessionsUpdated++;
      await write(
        'review_sessions',
        values,
        'sync_id = ?',
        [syncId],
        true,
        true,
      );
    }
  }

  return BackupApplyResult(
    lessonsAdded: lessonsAdded,
    lessonsUpdated: lessonsUpdated,
    sessionsAdded: sessionsAdded,
    sessionsUpdated: sessionsUpdated,
    skipped: skipped,
  );
}

Future<String> _uniqueLessonName(
  DatabaseExecutor db,
  String name,
  String syncId,
) async {
  for (var suffix = 2; suffix < 100; suffix++) {
    final candidate = '$name ($suffix)';
    final taken = await db.query(
      'lessons',
      columns: ['lesson_id'],
      where: 'name = ? COLLATE NOCASE AND sync_id IS NOT ?',
      whereArgs: [candidate, syncId],
      limit: 1,
    );
    if (taken.isEmpty) return candidate;
  }
  return '$name (بازیابی)';
}
