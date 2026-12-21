import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';

import '../../../core/config/app_config.dart';
import '../../../shared/data/exceptions.dart';
import '../../lessons/data/lesson_repository.dart';
import '../../review/data/review_repository.dart';
import '../../../shared/models/review_session.dart' show SessionSource;
import '../../../shared/utils/sync_utils.dart';
import '../../lessons/services/lesson_name_uniqueness.dart';
import '../../review/services/chain_rounds.dart';
import '../../../core/formatting/fa_format.dart';
import '../../../core/formatting/jalali.dart';

/// One row the importer could not use, with the reason it was skipped.
class ImportRowIssue {
  const ImportRowIssue({required this.rowNumber, required this.reason});

  /// 1-based row number in the file. Row 1 is the header row.
  final int rowNumber;

  /// User-facing Persian sentence that says what was wrong with the row.
  final String reason;
}

/// Summary of what an import did, shown to the user afterward.
class ImportResult {
  const ImportResult({
    required this.lessonsCreated,
    required this.lessonsMatched,
    required this.sessionsImported,
    required this.sessionsSkippedDuplicate,
    required this.rowsSkippedInvalid,
    this.invalidRows = const [],
  });

  final int lessonsCreated;
  final int lessonsMatched;
  final int sessionsImported;
  final int sessionsSkippedDuplicate;
  final int rowsSkippedInvalid;

  /// Every invalid row with its 1-based row number and reason. Empty when the
  /// file had no invalid rows.
  final List<ImportRowIssue> invalidRows;

  int get totalLessonsTouched => lessonsCreated + lessonsMatched;

  bool get hasWarnings =>
      sessionsSkippedDuplicate > 0 || rowsSkippedInvalid > 0;

  /// One Persian line per invalid row, ready for the post-import summary.
  List<String> get invalidRowLabels => [
        for (final issue in invalidRows)
          'ردیف ${faNum(issue.rowNumber)}: ${issue.reason}',
      ];
}

/// One lesson and its sessions, already parsed/decoded - the shape both the
/// CSV importer and [FirestoreSyncService] agree on, so they can share one
/// merge-by-name, dedupe-by-start-time algorithm instead of two.
class RemoteLessonGroup {
  const RemoteLessonGroup({
    required this.name,
    this.notes,
    this.category,
    this.isArchived,
    required this.sessions,
  });

  final String name;
  final String? notes;

  /// Optional category and archived flag from this app's own CSV. A Study OS
  /// file carries neither, so they stay null - "the file did not say", which
  /// leaves an existing lesson's values alone.
  final String? category;
  final bool? isArchived;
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
    this.source,
    this.rowNumber,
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

  /// Session provenance from this app's own CSV (`timed`/`quick`); null when
  /// the file does not name it, which is also how an older row is read.
  final SessionSource? source;

  /// 1-based row number in the CSV file for a row parsed from a file; null
  /// for a session that arrived through sync and has no file row.
  final int? rowNumber;
  final String? sessionName;
}

/// A file cell that carries real text. An empty or whitespace-only cell is
/// "the file did not say" and must not erase what a lesson already has.
String? _nonEmptyText(String? value) {
  if (value == null) return null;
  return value.trim().isEmpty ? null : value;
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
          initialInvalidRows: legacy.invalidRows,
          countsAsReview: countsAsReview,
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
    // Lesson metadata and provenance appended by this app's own CSV export;
    // all optional, so an older file or a Study OS backup still imports.
    final lessonCategoryIdx = headers.indexOf('lesson_category');
    final lessonArchivedIdx = headers.indexOf('lesson_archived');
    final reviewSourceIdx = headers.indexOf('review_source');

    String? cell(List<String> cols, int idx) {
      if (idx == -1 || idx >= cols.length) return null;
      final value = cols[idx];
      return value.isEmpty ? null : value;
    }

    /// A machine column is data, not prose: a spreadsheet re-save can pad it
    /// with spaces or write its digits in the Persian form, and both still
    /// name the same number or timestamp.
    String? trimmedCell(List<String> cols, int idx) => cell(cols, idx)?.trim();

    /// Text from a machine column written by this app's own export (the file
    /// carries `review_source`): that writer guards every machine text cell
    /// that starts with a formula character or an apostrophe by prefixing one
    /// apostrophe, so dropping exactly one leading apostrophe restores the
    /// user's text. A Study OS file has no such column and is read as-is.
    String? machineText(List<String> cols, int idx) {
      final value = cell(cols, idx);
      if (value == null) return null;
      if (reviewSourceIdx != -1 && value.startsWith("'")) {
        return value.substring(1);
      }
      return value;
    }

    // Group rows by the CSV's own lesson_id (an opaque string from the source
    // app - not reused as our id, only as a grouping key for this import),
    // preserving the first-seen name/notes per group.
    final lessonNamesById = <String, String>{};
    final lessonNotesById = <String, String?>{};
    final lessonCategoryById = <String, String?>{};
    final lessonArchivedById = <String, bool>{};
    final sessionsByLessonId = <String, List<RemoteSession>>{};
    final invalidRows = <ImportRowIssue>[];
    // A row has to reach every column the importer needs to read a row at
    // all; trailing optional columns may be left off by an older writer.
    var requiredSpan = 1;
    for (final idx in [
      lessonIdIdx,
      lessonNameIdx,
      if (reviewStartIdx != -1) reviewStartIdx,
    ]) {
      if (idx + 1 > requiredSpan) requiredSpan = idx + 1;
    }
    void invalid(int rowIndex, String reason) {
      invalidRows.add(
        ImportRowIssue(rowNumber: rowIndex + 1, reason: reason),
      );
    }

    for (var i = 1; i < rows.length; i++) {
      final cols = rows[i];
      if (cols.length > headers.length || cols.length < requiredSpan) {
        invalid(i, 'تعداد ستون‌های ردیف با سربرگ نمی‌خواند');
        continue;
      }
      final lessonId = trimmedCell(cols, lessonIdIdx);
      if (lessonId == null) {
        invalid(i, 'شناسهٔ درس خالی است');
        continue;
      }

      lessonNamesById.putIfAbsent(
        lessonId,
        () => machineText(cols, lessonNameIdx) ?? 'درس واردشده',
      );
      final lessonNotes = machineText(cols, lessonNotesIdx);
      if (lessonNotes != null) {
        lessonNotesById.putIfAbsent(lessonId, () => lessonNotes);
      }
      final lessonCategory = machineText(cols, lessonCategoryIdx);
      if (lessonCategory != null) {
        lessonCategoryById.putIfAbsent(lessonId, () => lessonCategory);
      }
      final archivedValue =
          switch ((trimmedCell(cols, lessonArchivedIdx) ?? '').toLowerCase()) {
        'true' || '1' || 'بله' => true,
        'false' || '0' || 'خیر' => false,
        _ => null,
      };
      if (archivedValue != null) {
        lessonArchivedById.putIfAbsent(lessonId, () => archivedValue);
      }

      final reviewId = trimmedCell(cols, reviewIdIdx);
      final startTimeStr = trimmedCell(cols, reviewStartIdx);
      if (reviewId == null && startTimeStr == null) {
        continue; // lesson-only row (no reviews yet in the source app)
      }
      if (startTimeStr == null || (reviewIdIdx != -1 && reviewId == null)) {
        invalid(i, 'ردیف مرور شناسه یا زمان شروع را کامل ندارد');
        continue;
      }

      final startTime = DateTime.tryParse(startTimeStr);
      if (startTime == null) {
        invalid(i, 'تاریخ شروع مرور قابل خواندن نیست');
        continue;
      }
      // The backup restore path already rejects an end that is not after the
      // start; a CSV row used to skip that check and store an inverted session,
      // whose completion timestamp feeds the FSRS replay and the learning
      // velocity as if it happened before the sitting began.
      final endTime = DateTime.tryParse(trimmedCell(cols, reviewEndIdx) ?? '');
      if (endTime != null && !endTime.isAfter(startTime)) {
        invalid(i, 'زمان پایان مرور باید بعد از زمان شروع باشد');
        continue;
      }
      final secondsCell = trimmedCell(cols, reviewSecondsIdx);
      final durationSeconds =
          secondsCell == null ? null : parseFaInt(secondsCell);
      if (secondsCell != null && durationSeconds == null) {
        invalid(i, 'مدت مرور عدد معتبری نیست');
        continue;
      }
      final minutesCell = trimmedCell(cols, reviewDurationIdx);
      final durationMinutes =
          minutesCell == null ? null : parseFaInt(minutesCell);
      if (durationSeconds == null &&
          minutesCell != null &&
          durationMinutes == null) {
        invalid(i, 'مدت مرور عدد معتبری نیست');
        continue;
      }
      final seconds = durationSeconds ?? ((durationMinutes ?? 0) * 60);
      if (seconds <= 0) {
        invalid(i, 'مدت مرور باید بزرگ‌تر از صفر باشد');
        continue;
      }

      final quality = parseFaInt(trimmedCell(cols, reviewQualityIdx) ?? '');
      final round = parseFaInt(trimmedCell(cols, reviewRoundIdx) ?? '');
      final queueNo = parseFaInt(trimmedCell(cols, reviewQueueNoIdx) ?? '');

      sessionsByLessonId.putIfAbsent(lessonId, () => []).add(
            RemoteSession(
              startTime: startTime,
              durationMinutes: durationMinutes ?? 0,
              durationSeconds: seconds,
              endTime: endTime,
              // `review_notes` is this app's own column; Study OS puts the
              // session title in `review_sessionName`.
              notes: machineText(cols, reviewNotesIdx),
              sessionName: machineText(cols, reviewNameIdx),
              countsAsReview: switch (
                  (trimmedCell(cols, reviewCountsIdx) ?? '').toLowerCase()) {
                'true' || '1' || 'بله' => true,
                'false' || '0' || 'خیر' => false,
                _ => null,
              },
              quality: isValidQuality(quality) ? quality : null,
              reviewRound: isValidReviewRound(round) ? round : null,
              queueReviewNo: (queueNo != null && queueNo >= 1) ? queueNo : null,
              source: SessionSource.fromDb(
                trimmedCell(cols, reviewSourceIdx),
              ),
              rowNumber: i + 1,
            ),
          );
    }

    if (lessonNamesById.isEmpty) {
      if (invalidRows.isNotEmpty) {
        return ImportResult(
          lessonsCreated: 0,
          lessonsMatched: 0,
          sessionsImported: 0,
          sessionsSkippedDuplicate: 0,
          rowsSkippedInvalid: invalidRows.length,
          invalidRows: invalidRows,
        );
      }
      throw const ValidationException('هیچ ردیف معتبری در این فایل پیدا نشد.');
    }

    final groups = lessonNamesById.entries.map((entry) {
      final csvLessonId = entry.key;
      return RemoteLessonGroup(
        // Normalized once, in _mergeGroups, so the name this group is matched
        // and stored under comes from the same rule as every other writer.
        name: entry.value,
        notes: lessonNotesById[csvLessonId],
        category: lessonCategoryById[csvLessonId],
        isArchived: lessonArchivedById[csvLessonId],
        sessions: sessionsByLessonId[csvLessonId] ?? const [],
      );
    }).toList();

    return _mergeGroups(
      groups,
      initialInvalidRows: invalidRows,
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
  ({List<RemoteLessonGroup> groups, List<ImportRowIssue> invalidRows})?
      _parseLegacyExport(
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
    final invalidRows = <ImportRowIssue>[];
    var requiredSpan = 1;
    for (final idx in [nameIdx, dateIdx, startIdx, endIdx]) {
      if (idx + 1 > requiredSpan) requiredSpan = idx + 1;
    }
    void invalid(int rowIndex, String reason) {
      invalidRows.add(
        ImportRowIssue(rowNumber: rowIndex + 1, reason: reason),
      );
    }

    for (var i = 1; i < rows.length; i++) {
      final cols = rows[i];
      if (cols.length > headers.length || cols.length < requiredSpan) {
        invalid(i, 'تعداد ستون‌های ردیف با سربرگ نمی‌خواند');
        continue;
      }
      String? cell(int idx) {
        if (idx == -1 || idx >= cols.length) return null;
        final value = cols[idx].trim();
        return value.isEmpty ? null : value;
      }

      final name = cell(nameIdx);
      if (name == null) {
        invalid(i, 'نام درس خالی است');
        continue;
      }
      final dateText = cell(dateIdx);
      final day = _legacyDate(dateText);
      if (day == null) {
        invalid(i, 'تاریخ ردیف قابل خواندن نیست');
        continue;
      }
      final startText = cell(startIdx);
      final start = startText == null ? null : parseFaClock(startText);
      if (start == null) {
        invalid(i, 'زمان شروع قابل خواندن نیست');
        continue;
      }
      final startTime = Jalali(day.year, day.month, day.day)
          .toDateTime(hour: start.$1, minute: start.$2);
      final endText = cell(endIdx);
      final end = endText == null ? null : parseFaClock(endText);
      if (endText != null && end == null) {
        invalid(i, 'زمان پایان قابل خواندن نیست');
        continue;
      }
      final minutesText = cell(minutesIdx);
      final minutes = minutesText == null ? null : parseFaDouble(minutesText);
      if (minutesText != null && minutes == null) {
        invalid(i, 'مدت مرور عدد معتبری نیست');
        continue;
      }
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
        invalid(i, 'مدت مرور باید بزرگ‌تر از صفر باشد');
        continue;
      }

      final quality = switch (cell(qualityIdx)) {
        'فراموش شد' => 0,
        'عادی' => 1,
        'آسان' => 2,
        'سخت' => 3,
        _ => null,
      };
      final round = parseFaInt(cell(roundIdx) ?? '');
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
              // Rounds are 1-based chain links like the Study OS path; an
              // impossible «۰» from a hand-edited sheet becomes unknown
              // instead of entering the replay as a corrupt link. Silently
              // clamping it would hide the bad value.
              reviewRound: isValidReviewRound(round) ? round : null,
              rowNumber: i + 1,
            ),
          );
    }

    // The header identified this sheet, so an empty list is an import with
    // every row counted invalid - never the "not a Study OS backup" message.
    return (
      groups: [
        for (final entry in byName.entries)
          RemoteLessonGroup(name: entry.key, sessions: entry.value),
      ],
      invalidRows: invalidRows,
    );
  }

  /// `۱۴۰۵/۰۹/۰۹` (or with dashes) in either digit set.
  ///
  /// Returns null for a date the calendar does not have: day 31 of Mehr, day
  /// 31 of Esfand, or a year outside the supported range. `Jalali` is plain
  /// arithmetic, so such a value used to roll over to the next month or year
  /// (or throw for a far year) instead of being counted as an invalid row.
  Jalali? _legacyDate(String? value) {
    if (value == null) return null;
    final parts = toWesternDigits(value).split(RegExp(r'[/-]'));
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    if (year < 1178 || year > 1633) return null;
    if (month < 1 || month > 12) return null;
    if (day < 1 || day > Jalali(year, month, 1).monthLength) return null;
    return Jalali(year, month, day);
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
    List<ImportRowIssue> initialInvalidRows = const [],
    bool countsAsReview = false,
  }) async {
    var lessonsCreated = 0;
    var lessonsMatched = 0;
    var sessionsImported = 0;
    var sessionsSkippedDuplicate = 0;
    final invalidRows = [...initialInvalidRows];
    // A session that arrived through sync has no file row to number; keep the
    // count honest even when it cannot be named by row.
    var unnumberedInvalid = 0;

    try {
      await _db.transaction((txn) async {
        // `lessons.name` is COLLATE NOCASE UNIQUE across soft-deleted rows too,
        // so the lookup has to include them - otherwise a name held by a
        // deleted lesson would fail the insert instead of matching.
        final existing = await txn.query(
          'lessons',
          columns: [
            'lesson_id',
            'name',
            'category',
            'description',
            'is_archived',
            'deleted_at',
          ],
        );
        final lessonIdByName = <String, int>{
          for (final row in existing)
            lessonNameKey(row['name'] as String): row['lesson_id'] as int,
        };
        final lessonsById = <int, Map<String, Object?>>{
          for (final row in existing)
            row['lesson_id'] as int: Map<String, Object?>.from(row),
        };
        final deletedLessonIds = <int>{
          for (final row in existing)
            if (row['deleted_at'] != null) row['lesson_id'] as int,
        };
        final touchedLessons = <int>{};
        final startTimesByLesson = <int, Set<String>>{};

        for (final group in groups) {
          final name = normalizeLessonName(group.name, 'درس واردشده');
          final nameKey = lessonNameKey(name);
          final now = DateTime.now().toUtc().toIso8601String();

          var lessonId = lessonIdByName[nameKey];
          if (lessonId != null) {
            lessonsMatched++;
            final wasDeleted = deletedLessonIds.remove(lessonId);
            // Only the first group that names a lesson applies its metadata,
            // so two source ids that collapse into one lesson cannot fight
            // over category/description/archive state.
            final firstTouch = touchedLessons.add(lessonId);
            if (firstTouch) {
              final current = lessonsById[lessonId];
              final updates = <String, Object?>{};
              // Importing sessions for a lesson the user previously deleted
              // is a clear signal they want it back; leaving it soft-deleted
              // would hide every imported row from history and statistics.
              if (wasDeleted) updates['deleted_at'] = null;
              final incomingCategory = _nonEmptyText(group.category);
              if (incomingCategory != null &&
                  current != null &&
                  incomingCategory != current['category']) {
                updates['category'] = incomingCategory;
              }
              final incomingDescription = _nonEmptyText(group.notes);
              if (incomingDescription != null &&
                  current != null &&
                  incomingDescription != current['description']) {
                updates['description'] = incomingDescription;
              }
              final archived = group.isArchived;
              if (archived != null) {
                final archivedInt = archived ? 1 : 0;
                if (current == null ||
                    archivedInt != (current['is_archived'] as int? ?? 0)) {
                  updates['is_archived'] = archivedInt;
                }
              } else if (wasDeleted &&
                  (current?['is_archived'] as int? ?? 0) != 0) {
                // An old file does not mention archive state; reviving a
                // deleted lesson brings it back into the active list as before.
                updates['is_archived'] = 0;
              }
              if (updates.isNotEmpty) {
                updates['updated_at'] = now;
                await txn.update(
                  'lessons',
                  updates,
                  where: 'lesson_id = ?',
                  whereArgs: [lessonId],
                );
                current?.addAll(updates);
              }
            }
          } else {
            final category = _nonEmptyText(group.category);
            final description = _nonEmptyText(group.notes);
            final archived = (group.isArchived ?? false) ? 1 : 0;
            lessonId = await txn.insert('lessons', {
              'sync_id': newSyncId(),
              'name': name,
              'category': category,
              'description': description,
              'created_at': now,
              'updated_at': now,
              'is_archived': archived,
            });
            lessonIdByName[nameKey] = lessonId;
            lessonsById[lessonId] = {
              'lesson_id': lessonId,
              'name': name,
              'category': category,
              'description': description,
              'is_archived': archived,
              'deleted_at': null,
            };
            touchedLessons.add(lessonId);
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
              if (session.rowNumber != null) {
                invalidRows.add(
                  ImportRowIssue(
                    rowNumber: session.rowNumber!,
                    reason: 'مدت مرور کمتر از حداقل مجاز است',
                  ),
                );
              } else {
                unnumberedInvalid++;
              }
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
              'source': session.source?.dbValue,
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
      rowsSkippedInvalid: invalidRows.length + unnumberedInvalid,
      invalidRows: invalidRows,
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
