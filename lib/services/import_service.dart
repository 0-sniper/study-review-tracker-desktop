import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';

import '../config/app_config.dart';
import '../data/exceptions.dart';
import '../data/lesson_repository.dart';
import '../data/review_repository.dart';
import '../utils/sync_utils.dart';
import 'lesson_name_uniqueness.dart';
import 'chain_rounds.dart';
import '../core/formatting/fa_format.dart';
import '../core/formatting/jalali.dart';

/// Summary of what an import did, shown to the user afterward.
class ImportResult {
  const ImportResult({
    required this.lessonsCreated,
    required this.lessonsMatched,
    required this.sessionsImported,
    required this.sessionsSkippedDuplicate,
    required this.rowsSkippedInvalid,
  });

  final int lessonsCreated;
  final int lessonsMatched;
  final int sessionsImported;
  final int sessionsSkippedDuplicate;
  final int rowsSkippedInvalid;

  int get totalLessonsTouched => lessonsCreated + lessonsMatched;

  bool get hasWarnings =>
      sessionsSkippedDuplicate > 0 || rowsSkippedInvalid > 0;
}

/// One lesson and its sessions, already parsed/decoded - the shape both the
/// CSV importer and [FirestoreSyncService] agree on, so they can share one
/// merge-by-name, dedupe-by-start-time algorithm instead of two.
class RemoteLessonGroup {
  const RemoteLessonGroup({
    required this.name,
    this.notes,
    required this.sessions,
  });

  final String name;
  final String? notes;
  final List<RemoteSession> sessions;
}

class RemoteSession {
  const RemoteSession({
    required this.startTime,
    this.durationMinutes = 0,
    this.sessionName,
    this.durationSeconds,
    this.endTime,
    this.notes,
    this.countsAsReview,
    this.quality,
    this.reviewRound,
    this.queueReviewNo,
  });

  final DateTime startTime;
  final int durationMinutes;

  /// Exact seconds when the file carries them (the app's own CSV does); a
  /// Study OS file only has whole minutes, and [durationMinutes] * 60 is used.
  final int? durationSeconds;
  final DateTime? endTime;
  final String? notes;

  /// Per-row queue flag from the app's own export, which overrides the
  /// dialog's blanket flag and restores the row exactly.
  final bool? countsAsReview;
  final int? quality;
  final int? reviewRound;
  final int? queueReviewNo;
  final String? sessionName;
}

/// Imports the CSV backup format produced by the "Study OS" web recorder:
/// one row per (lesson, review) pair, denormalized, with columns
/// lesson_id / lesson_name / lesson_notes / lesson_createdAt / review_id /
/// review_startTime / review_durationMinutes / review_sessionName. A lesson
/// with no reviews still gets one row with the review_* columns empty.
///
/// Lessons are matched to existing ones by name (case-insensitive), same as
/// the rest of the app enforces - importing the same file twice re-uses the
/// same lessons and skips sessions already present rather than duplicating
/// them.
///
/// The whole merge runs inside one transaction with batched inserts. It used
/// to await one INSERT per session with no transaction, so a 2,000-row backup
/// was 2,000 sequential round trips and a failure half-way left a partial
/// import with no way back.
class ImportService {
  ImportService(this.lessonRepository, this.reviewRepository);

  final LessonRepository lessonRepository;
  final ReviewRepository reviewRepository;

  Database get _db => lessonRepository.db;

  /// Opens a file picker for CSV, then imports the selected file.
  /// Returns null if the user cancelled the picker.
  ///
  /// [countsAsReview] flags every imported session for the review plan. It
  /// defaults to false because a Study OS backup is study history, not a
  /// declared review schedule - but the import dialog offers it, because
  /// without it years of imported history could never enter the queue.
  Future<ImportResult?> pickAndImportCsv({bool countsAsReview = false}) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV', extensions: ['csv']),
      ],
    );
    if (file == null) return null;

    // Explicit UTF-8: the platform default would mangle Persian lesson names.
    final bytes = await file.readAsBytes();
    return importCsv(
      decodeCsvBytes(bytes),
      countsAsReview: countsAsReview,
    );
  }

  /// Decodes a CSV file's bytes as UTF-8.
  ///
  /// A file saved in a Windows code page - the usual shape of a Persian CSV
  /// exported by another tool - used to reach the user as a raw
  /// `FormatException` inside the snackbar. This message names the problem
  /// and the fix instead.
  @visibleForTesting
  static String decodeCsvBytes(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const ValidationException(
        'این فایل با کدگذاری UTF-8 ذخیره نشده است؛ آن را با کدگذاری '
        'UTF-8 دوباره ذخیره کنید و بعد وارد کنید.',
      );
    }
  }

  Future<ImportResult> importCsv(
    String csvText, {
    bool countsAsReview = false,
  }) async {
    var cleanCsv = csvText;
    if (cleanCsv.isNotEmpty && cleanCsv.codeUnitAt(0) == 0xFEFF) {
      cleanCsv = cleanCsv.substring(1);
    }

    final rows = _parseCsvDocument(cleanCsv);
    if (rows.length < 2) {
      throw const ValidationException('فایل CSV هیچ ردیف داده‌ای ندارد.');
    }

    final headers = rows.first.map((header) => header.trim()).toList();
    final lessonIdIdx = headers.indexOf('lesson_id');
    final lessonNameIdx = headers.indexOf('lesson_name');
    if (lessonIdIdx == -1 || lessonNameIdx == -1) {
      // Older versions of this app exported a human-only sheet (Persian
      // headers, Jalali dates, Persian digits). Users still have those files,
      // so they are read here rather than rejected.
      final legacy = _parseLegacyExport(rows, headers);
      if (legacy != null) {
        return _mergeGroups(
          legacy.groups,
          initialRowsSkippedInvalid: legacy.invalidRows,
        );
      }
      throw const ValidationException(
        'این فایل شبیه پشتیبان CSV برنامهٔ Study OS نیست؛ ستون‌های '
        'lesson_id/lesson_name در آن پیدا نشد.',
      );
    }
    final lessonNotesIdx = headers.indexOf('lesson_notes');
    final reviewIdIdx = headers.indexOf('review_id');
    final reviewStartIdx = headers.indexOf('review_startTime');
    final reviewDurationIdx = headers.indexOf('review_durationMinutes');
    final reviewNameIdx = headers.indexOf('review_sessionName');
    // Appended by this app's own CSV export; absent from Study OS files.
    final reviewSecondsIdx = headers.indexOf('review_durationSeconds');
    final reviewEndIdx = headers.indexOf('review_endTime');
    final reviewNotesIdx = headers.indexOf('review_notes');
    final reviewCountsIdx = headers.indexOf('review_countsAsReview');
    final reviewQualityIdx = headers.indexOf('review_quality');
    final reviewRoundIdx = headers.indexOf('review_round');
    final reviewQueueNoIdx = headers.indexOf('review_queueNo');

    String? cell(List<String> cols, int idx) {
      if (idx == -1 || idx >= cols.length) return null;
      final value = cols[idx];
      return value.isEmpty ? null : value;
    }

    // Group rows by the CSV's own lesson_id (an opaque string from the source
    // app - not reused as our id, only as a grouping key for this import),
    // preserving the first-seen name/notes per group.
    final lessonNamesById = <String, String>{};
    final lessonNotesById = <String, String?>{};
    final sessionsByLessonId = <String, List<RemoteSession>>{};
    var rowsSkippedInvalid = 0;

    for (var i = 1; i < rows.length; i++) {
      final cols = rows[i];
      final lessonId = cell(cols, lessonIdIdx);
      if (lessonId == null) {
        rowsSkippedInvalid++;
        continue;
      }

      lessonNamesById.putIfAbsent(
        lessonId,
        () => cell(cols, lessonNameIdx) ?? 'درس واردشده',
      );
      lessonNotesById.putIfAbsent(lessonId, () => cell(cols, lessonNotesIdx));

      final reviewId = cell(cols, reviewIdIdx);
      final startTimeStr = cell(cols, reviewStartIdx);
      if (reviewId == null || startTimeStr == null) {
        continue; // lesson-only row (no reviews yet in the source app)
      }

      final startTime = DateTime.tryParse(startTimeStr);
      final durationMinutes = int.tryParse(cell(cols, reviewDurationIdx) ?? '');
      final durationSeconds = int.tryParse(cell(cols, reviewSecondsIdx) ?? '');
      final seconds = durationSeconds ?? ((durationMinutes ?? 0) * 60);
      if (startTime == null || seconds <= 0) {
        rowsSkippedInvalid++;
        continue;
      }

      final quality = int.tryParse(cell(cols, reviewQualityIdx) ?? '');
      final round = int.tryParse(cell(cols, reviewRoundIdx) ?? '');
      final queueNo = int.tryParse(cell(cols, reviewQueueNoIdx) ?? '');

      sessionsByLessonId.putIfAbsent(lessonId, () => []).add(
            RemoteSession(
              startTime: startTime,
              durationMinutes: durationMinutes ?? 0,
              durationSeconds: seconds,
              endTime: DateTime.tryParse(cell(cols, reviewEndIdx) ?? ''),
              // `review_notes` is this app's own column; Study OS puts the
              // session title in `review_sessionName`.
              notes: cell(cols, reviewNotesIdx),
              sessionName: cell(cols, reviewNameIdx),
              countsAsReview: switch (cell(cols, reviewCountsIdx)) {
                'true' || '1' || 'بله' => true,
                'false' || '0' || 'خیر' => false,
                _ => null,
              },
              quality: isValidQuality(quality) ? quality : null,
              reviewRound: isValidReviewRound(round) ? round : null,
              queueReviewNo: (queueNo != null && queueNo >= 1) ? queueNo : null,
            ),
          );
    }

    if (lessonNamesById.isEmpty) {
      throw const ValidationException('هیچ ردیف معتبری در این فایل پیدا نشد.');
    }

    final groups = lessonNamesById.entries.map((entry) {
      final csvLessonId = entry.key;
      return RemoteLessonGroup(
        // Normalized once, in _mergeGroups, so the name this group is matched
        // and stored under comes from the same rule as every other writer.
        name: entry.value,
        notes: lessonNotesById[csvLessonId],
        sessions: sessionsByLessonId[csvLessonId] ?? const [],
      );
    }).toList();

    return _mergeGroups(
      groups,
      initialRowsSkippedInvalid: rowsSkippedInvalid,
      countsAsReview: countsAsReview,
    );
  }

  /// Reads the CSV that earlier versions of this app wrote: nine Persian
  /// columns, a Jalali date, `HH:mm` times and Persian digits.
  ///
  /// Returns null when the header is not that sheet, so an unrelated file
  /// still gets the "not a Study OS backup" message instead of a misleading
  /// empty import. Rows are grouped by lesson name, the only key that sheet
  /// carried.
  ({List<RemoteLessonGroup> groups, int invalidRows})? _parseLegacyExport(
    List<List<String>> rows,
    List<String> headers,
  ) {
    final nameIdx = headers.indexOf('درس');
    final dateIdx = headers.indexOf('تاریخ');
    final startIdx = headers.indexOf('زمان شروع');
    final endIdx = headers.indexOf('زمان پایان');
    final minutesIdx = headers.indexOf('مدت (دقیقه)');
    if (nameIdx == -1 || dateIdx == -1 || startIdx == -1 || endIdx == -1) {
      return null;
    }
    final notesIdx = headers.indexOf('یادداشت');
    final queueIdx = headers.indexOf('در صف مرور');
    final qualityIdx = headers.indexOf('بازخورد');
    final roundIdx = headers.indexOf('راند');

    final byName = <String, List<RemoteSession>>{};
    var invalid = 0;

    for (var i = 1; i < rows.length; i++) {
      final cols = rows[i];
      String? cell(int idx) {
        if (idx == -1 || idx >= cols.length) return null;
        final value = cols[idx].trim();
        return value.isEmpty ? null : value;
      }

      final name = cell(nameIdx);
      final day = _legacyDate(cell(dateIdx));
      final start = _legacyClock(cell(startIdx));
      if (name == null || day == null || start == null) {
        invalid++;
        continue;
      }
      final startTime = Jalali(day.year, day.month, day.day)
          .toDateTime(hour: start.$1, minute: start.$2);
      final end = _legacyClock(cell(endIdx));
      final minutes = double.tryParse(toWesternDigits(cell(minutesIdx) ?? ''));
      var endTime = end == null
          ? null
          : Jalali(day.year, day.month, day.day)
              .toDateTime(hour: end.$1, minute: end.$2);
      var seconds = minutes == null ? 0 : (minutes * 60).round();
      if (endTime != null && endTime.isAfter(startTime)) {
        if (seconds <= 0) seconds = endTime.difference(startTime).inSeconds;
      } else {
        endTime = startTime.add(Duration(seconds: seconds));
      }
      if (seconds <= 0) {
        invalid++;
        continue;
      }

      final quality = switch (cell(qualityIdx)) {
        'فراموش شد' => 0,
        'عادی' => 1,
        'آسان' => 2,
        'سخت' => 3,
        _ => null,
      };
      byName.putIfAbsent(name, () => []).add(
            RemoteSession(
              startTime: startTime,
              durationSeconds: seconds,
              endTime: endTime,
              notes: cell(notesIdx),
              countsAsReview: switch (cell(queueIdx)) {
                'بله' => true,
                'خیر' => false,
                _ => null,
              },
              quality: quality,
              reviewRound: int.tryParse(toWesternDigits(cell(roundIdx) ?? '')),
            ),
          );
    }

    if (byName.isEmpty) return null;
    return (
      groups: [
        for (final entry in byName.entries)
          RemoteLessonGroup(name: entry.key, sessions: entry.value),
      ],
      invalidRows: invalid,
    );
  }

  /// `۱۴۰۵/۰۹/۰۹` (or with dashes) in either digit set.
  Jalali? _legacyDate(String? value) {
    if (value == null) return null;
    final parts = toWesternDigits(value).split(RegExp(r'[/-]'));
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    return Jalali(year, month, day);
  }

  /// `۱۲:۳۰` in either digit set.
  (int, int)? _legacyClock(String? value) {
    if (value == null) return null;
    final parts = toWesternDigits(value).split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return (hour, minute);
  }

  /// Merges already-fetched Firestore data (see FirestoreSyncService) using the
  /// exact same merge-by-name / dedupe-by-start-time rules as [importCsv].
  Future<ImportResult> importRemoteLessons(List<RemoteLessonGroup> groups) {
    return _mergeGroups(groups);
  }

  /// Shared core: for each group, find-or-create the lesson by name, then
  /// create any of its sessions that are not already present (by exact start
  /// time). This is the one place duplicate-prevention logic lives.
  ///
  /// [initialRowsSkippedInvalid] carries over the count of rows importCsv
  /// already rejected during parsing, before a RemoteLessonGroup could be built
  /// for them.
  Future<ImportResult> _mergeGroups(
    List<RemoteLessonGroup> groups, {
    int initialRowsSkippedInvalid = 0,
    bool countsAsReview = false,
  }) async {
    var lessonsCreated = 0;
    var lessonsMatched = 0;
    var sessionsImported = 0;
    var sessionsSkippedDuplicate = 0;
    var rowsSkippedInvalid = initialRowsSkippedInvalid;

    try {
      await _db.transaction((txn) async {
        // `lessons.name` is COLLATE NOCASE UNIQUE across soft-deleted rows too,
        // so the lookup has to include them - otherwise a name held by a
        // deleted lesson would fail the insert instead of matching.
        final existing = await txn.query(
          'lessons',
          columns: ['lesson_id', 'name', 'deleted_at'],
        );
        final lessonIdByName = <String, int>{
          for (final row in existing)
            lessonNameKey(row['name'] as String): row['lesson_id'] as int,
        };
        final deletedLessonIds = <int>{
          for (final row in existing)
            if (row['deleted_at'] != null) row['lesson_id'] as int,
        };
        final startTimesByLesson = <int, Set<String>>{};

        for (final group in groups) {
          final name = normalizeLessonName(group.name, 'درس واردشده');
          final nameKey = lessonNameKey(name);
          final now = DateTime.now().toUtc().toIso8601String();

          var lessonId = lessonIdByName[nameKey];
          if (lessonId != null) {
            lessonsMatched++;
            // Importing sessions for a lesson the user previously deleted is a
            // clear signal they want it back; leaving it soft-deleted would
            // hide every imported row from history and the statistics.
            if (deletedLessonIds.remove(lessonId)) {
              await txn.update(
                'lessons',
                {'deleted_at': null, 'is_archived': 0, 'updated_at': now},
                where: 'lesson_id = ?',
                whereArgs: [lessonId],
              );
            }
          } else {
            lessonId = await txn.insert('lessons', {
              'sync_id': newSyncId(),
              'name': name,
              'category': null,
              'description': group.notes,
              'created_at': now,
              'updated_at': now,
              'is_archived': 0,
            });
            lessonIdByName[nameKey] = lessonId;
            lessonsCreated++;
          }

          var knownStartTimes = startTimesByLesson[lessonId];
          if (knownStartTimes == null) {
            final rows = await txn.query(
              'review_sessions',
              columns: ['start_time'],
              where: 'lesson_id = ? AND deleted_at IS NULL',
              whereArgs: [lessonId],
            );
            knownStartTimes = {
              for (final row in rows)
                if (row['start_time'] is String) row['start_time'] as String,
            };
            startTimesByLesson[lessonId] = knownStartTimes;
          }

          // One batch per lesson instead of one awaited INSERT per session.
          final batch = txn.batch();
          var queued = 0;
          for (final session in group.sessions) {
            final startKey = session.startTime.toUtc().toIso8601String();
            if (knownStartTimes.contains(startKey)) {
              sessionsSkippedDuplicate++;
              continue;
            }
            final durationSeconds =
                session.durationSeconds ?? session.durationMinutes * 60;
            if (durationSeconds < AppConfig.minSessionSeconds) {
              rowsSkippedInvalid++;
              continue;
            }
            final endTime = session.endTime ??
                session.startTime.add(Duration(seconds: durationSeconds));
            batch.insert('review_sessions', {
              'sync_id': newSyncId(),
              'lesson_id': lessonId,
              'start_time': startKey,
              'end_time': endTime.toUtc().toIso8601String(),
              'duration_seconds': durationSeconds,
              // A row from this app's own backup says whether it was flagged;
              // a Study OS file leaves that to the import dialog.
              'counts_as_review':
                  (session.countsAsReview ?? countsAsReview) ? 1 : 0,
              'quality': session.quality,
              'review_round': session.reviewRound,
              'queue_review_no': session.queueReviewNo,
              'notes': session.notes ?? session.sessionName,
              'created_at': now,
              'updated_at': now,
            });
            queued++;
            // Guards against the same start time appearing twice in one file.
            knownStartTimes.add(startKey);
          }
          if (queued > 0) {
            await batch.commit(noResult: true);
            sessionsImported += queued;
          }
        }
      });
    } on DatabaseException catch (e) {
      throw RepositoryException('ورود داده‌ها ناموفق بود: $e');
    }

    return ImportResult(
      lessonsCreated: lessonsCreated,
      lessonsMatched: lessonsMatched,
      sessionsImported: sessionsImported,
      sessionsSkippedDuplicate: sessionsSkippedDuplicate,
      rowsSkippedInvalid: rowsSkippedInvalid,
    );
  }

  /// RFC4180-style parser over the whole document rather than line by line.
  ///
  /// The old parser split on newlines first and only then handled quotes, so a
  /// quoted field containing a newline - which its own doc comment promised to
  /// support - was torn across two "rows". Scanning the document once handles
  /// that correctly and costs nothing extra.
  List<List<String>> _parseCsvDocument(String text) {
    final rows = <List<String>>[];
    var cells = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;
    var index = 0;

    void endCell() {
      cells.add(cell.toString());
      cell.clear();
    }

    void endRow() {
      endCell();
      rows.add(cells);
      cells = <String>[];
    }

    while (index < text.length) {
      final char = text[index];
      if (inQuotes) {
        if (char == '"') {
          if (index + 1 < text.length && text[index + 1] == '"') {
            cell.write('"');
            index += 2;
            continue;
          }
          inQuotes = false;
          index++;
          continue;
        }
        cell.write(char);
        index++;
        continue;
      }

      if (char == '"') {
        inQuotes = true;
        index++;
      } else if (char == ',') {
        endCell();
        index++;
      } else if (char == '\r') {
        if (index + 1 < text.length && text[index + 1] == '\n') index++;
        endRow();
        index++;
      } else if (char == '\n') {
        endRow();
        index++;
      } else {
        cell.write(char);
        index++;
      }
    }
    endRow();

    return rows
        .where((row) => row.any((value) => value.trim().isNotEmpty))
        .toList();
  }
}
