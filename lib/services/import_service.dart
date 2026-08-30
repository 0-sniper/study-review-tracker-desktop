import 'dart:convert'; // ← FIX: explicit UTF-8 decode

import 'package:file_selector/file_selector.dart';

import '../data/exceptions.dart';
import '../data/lesson_repository.dart';
import '../data/review_repository.dart';
import '../models/lesson.dart';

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

  bool get hasWarnings => sessionsSkippedDuplicate > 0 || rowsSkippedInvalid > 0;
}

class _ImportedSession {
  const _ImportedSession({
    required this.startTime,
    required this.durationMinutes,
    this.sessionName,
  });

  final DateTime startTime;
  final int durationMinutes;
  final String? sessionName;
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
    required this.durationMinutes,
    this.sessionName,
  });

  final DateTime startTime;
  final int durationMinutes;
  final String? sessionName;
}

/// Imports the CSV backup format produced by the "Study OS" web recorder:
/// one row per (lesson, review) pair, denormalized, with columns
/// lesson_id / lesson_name / lesson_notes / lesson_createdAt / review_id /
/// review_startTime / review_durationMinutes / review_sessionName. A lesson
/// with no reviews still gets one row with the review_* columns empty.
///
/// Lessons are matched to existing ones by name (case-insensitive), same
/// as the rest of the app enforces - importing the same file twice re-uses
/// the same lessons and, via existsWithStartTime, skips sessions already
/// present rather than duplicating them.
class ImportService {
  ImportService(this.lessonRepository, this.reviewRepository);

  final LessonRepository lessonRepository;
  final ReviewRepository reviewRepository;

  /// Opens a file picker for CSV, then imports the selected file.
  /// Returns null if the user cancelled the picker.
  Future<ImportResult?> pickAndImportCsv() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV', extensions: ['csv']),
      ],
    );
    if (file == null) return null;

    // ==================== FIX: Explicit UTF-8 ====================
    final bytes = await file.readAsBytes();
    final content = utf8.decode(bytes);
    // ===========================================================

    return importCsv(content);
  }

  Future<ImportResult> importCsv(String csvText) async {
    // ==================== FIX: Strip UTF-8 BOM ====================
    var cleanCsv = csvText;
    if (cleanCsv.isNotEmpty && cleanCsv.codeUnitAt(0) == 0xFEFF) {
      cleanCsv = cleanCsv.substring(1);
    }
    // =============================================================

    final lines = cleanCsv
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .toList();

    if (lines.length < 2) {
      throw const ValidationException('فایل CSV هیچ ردیف داده‌ای ندارد.');
    }

    final headers = _parseCsvLine(lines.first).map((h) => h.trim()).toList();
    final lessonIdIdx = headers.indexOf('lesson_id');
    final lessonNameIdx = headers.indexOf('lesson_name');
    if (lessonIdIdx == -1 || lessonNameIdx == -1) {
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

    String? cell(List<String> cols, int idx) {
      if (idx == -1 || idx >= cols.length) return null;
      final value = cols[idx];
      return value.isEmpty ? null : value;
    }

    // Group rows by the CSV's own lesson_id (an opaque string from the
    // source app - not reused as our id, only as a grouping key for this
    // import), preserving the first-seen name/notes per group.
    final lessonNamesById = <String, String>{};
    final lessonNotesById = <String, String?>{};
    final sessionsByLessonId = <String, List<_ImportedSession>>{};
    var rowsSkippedInvalid = 0;

    for (var i = 1; i < lines.length; i++) {
      final cols = _parseCsvLine(lines[i]);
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
      if (startTime == null || durationMinutes == null || durationMinutes <= 0) {
        rowsSkippedInvalid++;
        continue;
      }

      sessionsByLessonId.putIfAbsent(lessonId, () => []).add(
        _ImportedSession(
          startTime: startTime,
          durationMinutes: durationMinutes,
          sessionName: cell(cols, reviewNameIdx),
        ),
      );
    }

    if (lessonNamesById.isEmpty) {
      throw const ValidationException('هیچ ردیف معتبری در این فایل پیدا نشد.');
    }

    final groups = lessonNamesById.entries.map((entry) {
      final csvLessonId = entry.key;
      final rawName = entry.value.trim();
      return RemoteLessonGroup(
        name: rawName.isEmpty ? 'درس واردشده' : rawName,
        notes: lessonNotesById[csvLessonId],
        sessions: (sessionsByLessonId[csvLessonId] ?? const [])
            .map(
              (s) => RemoteSession(
                startTime: s.startTime,
                durationMinutes: s.durationMinutes,
                sessionName: s.sessionName,
              ),
            )
            .toList(),
      );
    }).toList();

    return _mergeGroups(groups, initialRowsSkippedInvalid: rowsSkippedInvalid);
  }

  /// Merges already-fetched Firestore data (see FirestoreSyncService) using
  /// the exact same merge-by-name / dedupe-by-start-time rules as
  /// [importCsv] - safe to call repeatedly with the same data, and safe to
  /// call alongside CSV import, since both end up at the same lessons.
  Future<ImportResult> importRemoteLessons(List<RemoteLessonGroup> groups) {
    return _mergeGroups(groups);
  }

  /// Shared core: for each group, find-or-create the lesson by name, then
  /// create any of its sessions that aren't already present (by exact
  /// start time). This is the one place duplicate-prevention logic lives -
  /// both `importCsv` and `importRemoteLessons` build a
  /// `List<RemoteLessonGroup>` and hand it here rather than merging
  /// independently. [initialRowsSkippedInvalid] carries over the count of
  /// rows importCsv already rejected during CSV parsing itself (before a
  /// RemoteLessonGroup could even be built for them).
  Future<ImportResult> _mergeGroups(
    List<RemoteLessonGroup> groups, {
    int initialRowsSkippedInvalid = 0,
  }) async {
    final existingLessons = await lessonRepository.getAll(
      includeArchived: true,
    );
    final lessonsByName = <String, Lesson>{
      for (final lesson in existingLessons) lesson.name.toLowerCase(): lesson,
    };

    var lessonsCreated = 0;
    var lessonsMatched = 0;
    var sessionsImported = 0;
    var sessionsSkippedDuplicate = 0;
    var rowsSkippedInvalid = initialRowsSkippedInvalid;

    for (final group in groups) {
      final rawName = group.name.trim();
      final name = rawName.isEmpty ? 'درس واردشده' : rawName;
      final nameKey = name.toLowerCase();

      var lesson = lessonsByName[nameKey];
      if (lesson != null) {
        lessonsMatched++;
      } else {
        try {
          lesson = await lessonRepository.create(name, null, group.notes);
          lessonsCreated++;
        } on ValidationException {
          // Another group in this same batch already created it a moment
          // ago (two source ids sharing one name) - reuse it instead of
          // failing the whole import.
          final refreshed = await lessonRepository.getAll(
            includeArchived: true,
          );
          lesson = refreshed.firstWhere(
            (l) => l.name.toLowerCase() == nameKey,
            orElse: () => throw RepositoryException(
              'یافتن درس «$name» پس از تعارض نام ممکن نشد.',
            ),
          );
          lessonsMatched++;
          // Keep the cache complete so a third group with the same name does
          // not trigger another full reload.
          for (final existing in refreshed) {
            lessonsByName.putIfAbsent(existing.name.toLowerCase(), () => existing);
          }
        }
        lessonsByName[nameKey] = lesson;
      }

      // One query per lesson instead of one per session in the file.
      final existingStartTimes =
          await reviewRepository.startTimesForLesson(lesson.lessonId!);

      for (final session in group.sessions) {
        final startKey = session.startTime.toUtc().toIso8601String();
        if (existingStartTimes.contains(startKey)) {
          sessionsSkippedDuplicate++;
          continue;
        }

        final endTime = session.startTime.add(
          Duration(minutes: session.durationMinutes),
        );
        try {
          await reviewRepository.create(
            lesson.lessonId!,
            session.startTime,
            endTime,
            countsAsReview: false,
            notes: session.sessionName,
          );
          sessionsImported++;
          // Guards against the same start time appearing twice in one file.
          existingStartTimes.add(startKey);
        } on ValidationException {
          rowsSkippedInvalid++;
        }
      }
    }

    return ImportResult(
      lessonsCreated: lessonsCreated,
      lessonsMatched: lessonsMatched,
      sessionsImported: sessionsImported,
      sessionsSkippedDuplicate: sessionsSkippedDuplicate,
      rowsSkippedInvalid: rowsSkippedInvalid,
    );
  }

  /// Mirrors the source app's own CSV parser exactly (RFC4180-style: fields
  /// containing commas/quotes/newlines are wrapped in "..." with "" as an
  /// escaped quote), so anything it can export, this can read back.
  List<String> _parseCsvLine(String line) {
    final cells = <String>[];
    var cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      final next = i + 1 < line.length ? line[i + 1] : null;

      if (inQuotes) {
        if (char == '"' && next == '"') {
          cell.write('"');
          i++;
        } else if (char == '"') {
          inQuotes = false;
        } else {
          cell.write(char);
        }
      } else {
        if (char == ',') {
          cells.add(cell.toString());
          cell = StringBuffer();
        } else if (char == '"') {
          inQuotes = true;
        } else {
          cell.write(char);
        }
      }
    }
    cells.add(cell.toString());
    return cells;
  }
}