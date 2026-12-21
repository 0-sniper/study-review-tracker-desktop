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

import '../../../core/formatting/fa_format.dart';
import '../../../shared/data/exceptions.dart';
import '../../../shared/models/lesson.dart';
import '../../../shared/models/review_session.dart';
import '../../../shared/utils/sync_utils.dart';
import '../../lessons/services/lesson_name_uniqueness.dart';
import '../../review/services/chain_rounds.dart';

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

/// One row the backup restore could not use, with its section, 1-based row
/// number inside that section's array and the reason it was skipped.
class BackupIssue {
  const BackupIssue({
    required this.section,
    required this.rowNumber,
    required this.reason,
  });

  /// «درس» or «مرور» - the JSON array this row came from.
  final String section;

  /// 1-based row number inside its section array.
  final int rowNumber;

  /// User-facing Persian sentence that says what was wrong with the row.
  final String reason;
}

/// Validated backup contents: camelCase maps in the same shape the sync
/// payloads use, plus the lesson link sessions resolve through on import.
class BackupContents {
  const BackupContents({
    required this.lessons,
    required this.reviews,
    required this.skippedEntries,
    this.issues = const [],
    this.lessonRowNumbers = const [],
    this.reviewRowNumbers = const [],
  });

  final List<Map<String, Object?>> lessons;
  final List<Map<String, Object?>> reviews;

  /// Entries dropped while decoding (missing sync id, wrong shape).
  final int skippedEntries;

  /// Decode-time issues, numbered in the original JSON arrays.
  final List<BackupIssue> issues;

  /// Original 1-based row numbers of [lessons] and [reviews]; empty when the
  /// contents were built directly (tests), where index + 1 is used.
  final List<int> lessonRowNumbers;
  final List<int> reviewRowNumbers;
}

/// What a preview/apply run found, in Persian-ready counts.
class BackupApplyResult {
  const BackupApplyResult({
    this.lessonsAdded = 0,
    this.lessonsUpdated = 0,
    this.sessionsAdded = 0,
    this.sessionsUpdated = 0,
    this.skipped = 0,
    this.issues = const [],
  });

  final int lessonsAdded;
  final int lessonsUpdated;
  final int sessionsAdded;
  final int sessionsUpdated;
  final int skipped;

  /// Every skipped row with its section, 1-based row number and reason.
  final List<BackupIssue> issues;

  bool get isEmpty =>
      lessonsAdded == 0 &&
      lessonsUpdated == 0 &&
      sessionsAdded == 0 &&
      sessionsUpdated == 0;

  /// One Persian line per skipped row, ready for the restore summary.
  List<String> get issueLabels => [
        for (final issue in issues)
          '${issue.section} ردیف ${faNum(issue.rowNumber)}: ${issue.reason}',
      ];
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
  final rawLessons = decoded['lessons'];
  if (rawLessons is! List) {
    throw const ValidationException(
      'بخش «درس‌ها» در این پشتیبان کامل یا معتبر نیست.',
    );
  }
  final rawReviews = decoded['reviews'];
  if (rawReviews is! List) {
    throw const ValidationException(
      'بخش «مرورها» در این پشتیبان کامل یا معتبر نیست.',
    );
  }
  var skipped = 0;
  final issues = <BackupIssue>[];
  (List<Map<String, Object?>>, List<int>) entries(
    List<Object?> list,
    String section,
  ) {
    final out = <Map<String, Object?>>[];
    final rowNumbers = <int>[];
    for (var i = 0; i < list.length; i++) {
      final entry = list[i];
      final rowNumber = i + 1;
      String? reason;
      if (entry is! Map<String, Object?>) {
        reason = 'ساختار این ردیف معتبر نیست';
      } else {
        final syncId = entry['syncId'];
        if (syncId is! String || syncId.isEmpty) {
          reason = 'شناسهٔ همگام‌سازی خالی یا نامعتبر است';
        }
      }
      if (reason != null) {
        skipped++;
        issues.add(
          BackupIssue(
            section: section,
            rowNumber: rowNumber,
            reason: reason,
          ),
        );
        continue;
      }
      out.add(entry as Map<String, Object?>);
      rowNumbers.add(rowNumber);
    }
    return (out, rowNumbers);
  }

  final lessonEntries = entries(rawLessons, 'درس');
  final reviewEntries = entries(rawReviews, 'مرور');
  return BackupContents(
    lessons: lessonEntries.$1,
    reviews: reviewEntries.$1,
    skippedEntries: skipped,
    issues: issues,
    lessonRowNumbers: lessonEntries.$2,
    reviewRowNumbers: reviewEntries.$2,
  );
}

String? _dateFieldsError(Map<String, Object?> row, String kind) {
  for (final field in ['createdAt', 'updatedAt', 'deletedAt']) {
    final value = row[field];
    if (value != null && value is! String) {
      return 'تاریخ «$field» در ردیف $kind باید متن باشد';
    }
  }
  final createdAt = row['createdAt'];
  if (createdAt is! String || createdAt.trim().isEmpty) {
    return 'تاریخ ایجاد $kind در ردیف موجود نیست';
  }
  for (final field in ['createdAt', 'updatedAt', 'deletedAt']) {
    final value = row[field];
    if (value is String &&
        value.trim().isNotEmpty &&
        DateTime.tryParse(value) == null) {
      return 'تاریخ «$field» در ردیف $kind معتبر نیست';
    }
  }
  return null;
}

String? _lessonRowError(Map<String, Object?> lesson) {
  final syncId = lesson['syncId'];
  if (syncId is! String || syncId.isEmpty) {
    return 'شناسهٔ همگام‌سازی درس خالی یا نامعتبر است';
  }
  final name = lesson['name'];
  if (name is! String || name.trim().isEmpty) {
    return 'نام درس خالی یا نامعتبر است';
  }
  final category = lesson['category'];
  if (category != null && category is! String) {
    return 'ستون «category» در ردیف درس باید متن باشد';
  }
  final description = lesson['description'];
  if (description != null && description is! String) {
    return 'ستون «description» در ردیف درس باید متن باشد';
  }
  final archived = lesson['isArchived'];
  if (archived != null && archived is! bool) {
    return 'وضعیت بایگانی درس باید بله یا خیر باشد';
  }
  return _dateFieldsError(lesson, 'درس');
}

String? _reviewRowError(Map<String, Object?> review) {
  final syncId = review['syncId'];
  if (syncId is! String || syncId.isEmpty) {
    return 'شناسهٔ همگام‌سازی مرور خالی یا نامعتبر است';
  }
  final lessonSyncId = review['lessonSyncId'];
  if (lessonSyncId != null && lessonSyncId is! String) {
    return 'شناسهٔ درس در ردیف مرور باید متن باشد';
  }
  final title = review['title'];
  if (title != null && title is! String) {
    return 'عنوان مرور باید متن باشد';
  }
  final counts = review['countsAsReview'];
  if (counts != null && counts is! bool) {
    return 'وضعیت صف مرور باید بله یا خیر باشد';
  }
  final duration = review['durationSeconds'];
  if (duration is! num || duration <= 0) {
    return 'مدت مرور باید عددی بزرگ‌تر از صفر باشد';
  }
  for (final field in ['quality', 'reviewRound', 'queueReviewNo']) {
    final value = review[field];
    if (value != null && value is! num) {
      return 'ستون «$field» در ردیف مرور باید عدد باشد';
    }
  }
  final source = review['source'];
  if (source != null && source is! String) {
    return 'نوع جلسه در ردیف مرور باید متن باشد';
  }
  final dates = _dateFieldsError(review, 'مرور');
  if (dates != null) return dates;
  final start = review['startTime'];
  if (start is! String || DateTime.tryParse(start) == null) {
    return 'تاریخ شروع مرور معتبر نیست';
  }
  final end = review['endTime'];
  if (end is! String || DateTime.tryParse(end) == null) {
    return 'تاریخ پایان مرور معتبر نیست';
  }
  if (!DateTime.parse(end).isAfter(DateTime.parse(start))) {
    return 'زمان پایان مرور باید بعد از زمان شروع باشد';
  }
  return null;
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
  final issues = <BackupIssue>[...contents.issues];
  void skipRow(String section, int rowNumber, String reason) {
    skipped++;
    issues.add(
      BackupIssue(section: section, rowNumber: rowNumber, reason: reason),
    );
  }

  int rowNumberFor(List<int> rowNumbers, int index) =>
      index < rowNumbers.length ? rowNumbers[index] : index + 1;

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

  for (var i = 0; i < contents.lessons.length; i++) {
    final lesson = contents.lessons[i];
    final rowNumber = rowNumberFor(contents.lessonRowNumbers, i);
    final rowError = _lessonRowError(lesson);
    if (rowError != null) {
      skipRow('درس', rowNumber, rowError);
      continue;
    }
    final syncId = lesson['syncId'] as String;
    final existing = await db.query(
      'lessons',
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    var name = normalizeLessonName(
      lesson['name'] as String,
      'درس بدون نام',
    );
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
      name = await uniqueLessonName(db, name, syncId);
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

  for (var i = 0; i < contents.reviews.length; i++) {
    final review = contents.reviews[i];
    final rowNumber = rowNumberFor(contents.reviewRowNumbers, i);
    final rowError = _reviewRowError(review);
    if (rowError != null) {
      skipRow('مرور', rowNumber, rowError);
      continue;
    }
    final syncId = review['syncId'] as String;
    final lessonSyncId = review['lessonSyncId'] as String?;
    // -1 marks a lesson this same run inserts: resolvable for counting in
    // preview, and always replaced by the real id in apply (the map above
    // is built after the lesson writes).
    final lessonId = lessonSyncId != null && lessonSyncId.isNotEmpty
        ? lessonIdBySyncId[lessonSyncId] ??
            (pendingLessonSyncIds.contains(lessonSyncId) ? -1 : null)
        : null;
    if (lessonId == null) {
      skipRow(
        'مرور',
        rowNumber,
        'درس این مرور در پشتیبان یا پایگاه‌داده پیدا نشد',
      );
      continue;
    }
    final startTime = review['startTime'] as String;
    final endTime = review['endTime'] as String;
    final existing = await db.query(
      'review_sessions',
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    // Optional controls are read with the same boundaries the editor and the
    // CSV importer enforce: an out-of-range rating, round or badge becomes
    // "unknown" instead of entering the replay and the history badge as a
    // corrupt link. The session itself is still restored.
    final rawQuality = (review['quality'] as num?)?.toInt();
    final rawReviewRound = (review['reviewRound'] as num?)?.toInt();
    final rawQueueReviewNo = (review['queueReviewNo'] as num?)?.toInt();
    final values = {
      'sync_id': syncId,
      'lesson_id': lessonId,
      'start_time': startTime,
      'end_time': endTime,
      'duration_seconds': (review['durationSeconds'] as num).toInt(),
      'counts_as_review': review['countsAsReview'] == true ? 1 : 0,
      'quality': isValidQuality(rawQuality) ? rawQuality : null,
      'review_round':
          isValidReviewRound(rawReviewRound) ? rawReviewRound : null,
      'queue_review_no': rawQueueReviewNo != null && rawQueueReviewNo >= 1
          ? rawQueueReviewNo
          : null,
      // A v1 backup has no `source`; the session's provenance is then simply
      // unknown, which `SessionSource.fromDb(null)` returns as null.
      'source': SessionSource.fromDb(review['source'] as String?)?.dbValue,
      'notes': review['title'] is String ? review['title'] : null,
      'created_at': review['createdAt'] as String,
      'updated_at': review['updatedAt'] is String
          ? review['updatedAt'] as String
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
    issues: issues,
  );
}
