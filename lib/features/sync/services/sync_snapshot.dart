import 'dart:convert';

import '../../../shared/data/exceptions.dart';

/// Marker written into every local sync snapshot from version 1 on.
///
/// A snapshot is the payload `sync_backups` stores: the copy taken before each
/// sync pass and before every restore. It travels nowhere, but it outlives the
/// build that wrote it and is the only thing that can bring replaced data back,
/// which is why it now says what it is and which shape it has.
const String syncSnapshotFormat = 'study-review-tracker-sync-snapshot';

/// The payload version this build writes.
///
/// Version 0 is every snapshot written before this tag existed: a bare
/// `{'lessons': [...], 'reviews': [...]}`. Those stay readable - the restore
/// list is full of them on any existing install - and their upgrade happens in
/// memory; the row on disk is never rewritten behind the user's back.
const int syncSnapshotVersion = 1;

/// Columns a snapshot row may name, matching `AppDatabase._onCreate`.
///
/// `test/sync_snapshot_test.dart` pins both sets to the live tables, so a
/// migration that adds or renames a column fails there instead of at restore
/// time, where the only visible outcome would be a refused backup.
const Set<String> lessonSnapshotColumns = <String>{
  'lesson_id',
  'sync_id',
  'name',
  'category',
  'description',
  'created_at',
  'updated_at',
  'deleted_at',
  'is_archived',
};

const Set<String> reviewSnapshotColumns = <String>{
  'session_id',
  'sync_id',
  'lesson_id',
  'start_time',
  'end_time',
  'duration_seconds',
  'counts_as_review',
  'quality',
  'review_round',
  'queue_review_no',
  'source',
  'notes',
  'created_at',
  'updated_at',
  'deleted_at',
};

/// Columns a row cannot do without: the tables declare them NOT NULL, and a
/// row without its identity or its owner would be stored as a different row
/// than the one that was backed up.
const List<String> lessonSnapshotRequired = <String>['name', 'created_at'];

const List<String> reviewSnapshotRequired = <String>[
  'lesson_id',
  'start_time',
  'end_time',
  'duration_seconds',
  'created_at',
];

/// One decoded snapshot, already upgraded to the current version.
class SyncSnapshot {
  const SyncSnapshot({
    required this.version,
    required this.lessons,
    required this.reviews,
  });

  /// The version the payload was written with (0 for the untagged shape).
  final int version;
  final List<Map<String, Object?>> lessons;
  final List<Map<String, Object?>> reviews;
}

/// Encodes [lessons] and [reviews] as one versioned payload.
///
/// The caller runs this off the UI isolate: serializing a full history is long
/// enough to drop frames.
String encodeSyncSnapshot({
  required List<Map<String, Object?>> lessons,
  required List<Map<String, Object?>> reviews,
}) =>
    jsonEncode(<String, Object?>{
      'format': syncSnapshotFormat,
      'version': syncSnapshotVersion,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'lessons': lessons,
      'reviews': reviews,
    });

/// Reads a stored payload, accepting the untagged version 0 as well.
///
/// A restore replaces the entire database, so a payload that cannot be
/// restored *completely* is refused before anything is deleted. Unknown
/// versions, a foreign format, rows that are not objects, rows naming a column
/// this build does not have, rows missing a required column, duplicate ids and
/// reviews whose lesson is not in the snapshot all throw [ValidationException]
/// with a message the dialog can show as it stands.
SyncSnapshot decodeSyncSnapshot(String payload) {
  final Object? decoded;
  try {
    decoded = jsonDecode(payload);
  } on FormatException {
    throw const ValidationException('پروندهٔ پشتیبان خوانا نیست.');
  }
  if (decoded is! Map<String, Object?>) {
    throw const ValidationException('این پشتیبان معتبر نیست.');
  }
  final format = decoded['format'];
  if (format != null && format != syncSnapshotFormat) {
    throw const ValidationException(
      'این فایل، پشتیبان هم‌گام‌سازی این برنامه نیست.',
    );
  }
  final rawVersion = decoded['version'];
  if (rawVersion != null && rawVersion is! int) {
    throw const ValidationException('نسخهٔ این پشتیبان پشتیبانی نمی‌شود.');
  }
  final version = (rawVersion as int?) ?? 0;
  if (version < 0) {
    throw const ValidationException('نسخهٔ این پشتیبان پشتیبانی نمی‌شود.');
  }
  if (version > syncSnapshotVersion) {
    throw const ValidationException(
      'این پشتیبان با نسخهٔ جدیدتری از برنامه ساخته شده است. '
      'برنامه را به‌روزرسانی کنید و دوباره تلاش کنید.',
    );
  }

  final lessons = _rows(
    decoded['lessons'],
    columns: lessonSnapshotColumns,
    required: lessonSnapshotRequired,
    label: 'درس',
  );
  final reviews = _rows(
    decoded['reviews'],
    columns: reviewSnapshotColumns,
    required: reviewSnapshotRequired,
    label: 'مرور',
  );
  _requireInteger(lessons, 'lesson_id', 'درس');
  _requireInteger(reviews, 'lesson_id', 'مرور');
  _requireInteger(reviews, 'session_id', 'مرور');
  _requireInteger(reviews, 'duration_seconds', 'مرور');
  _requireUnique(lessons, 'lesson_id', 'درس');
  _requireUnique(reviews, 'session_id', 'مرور');
  _requireLessonLinks(lessons, reviews);

  return SyncSnapshot(version: version, lessons: lessons, reviews: reviews);
}

List<Map<String, Object?>> _rows(
  Object? value, {
  required Set<String> columns,
  required List<String> required,
  required String label,
}) {
  if (value == null) return const <Map<String, Object?>>[];
  if (value is! List) {
    throw ValidationException('بخش $label در این پشتیبان معتبر نیست.');
  }
  final rows = <Map<String, Object?>>[];
  for (final entry in value) {
    if (entry is! Map<String, Object?>) {
      throw ValidationException(
        'ردیف نامعتبر در بخش $label پشتیبان هست؛ بازیابی انجام نشد.',
      );
    }
    for (final key in entry.keys) {
      if (!columns.contains(key)) {
        throw ValidationException(
          'پشتیبان در بخش $label ستون ناشناختهٔ «$key» دارد؛ '
          'با این نسخهٔ برنامه بازیابی نمی‌شود.',
        );
      }
    }
    for (final column in required) {
      if (entry[column] == null) {
        throw ValidationException(
          'پشتیبان در بخش $label ستون «$column» را ندارد؛ بازیابی انجام نشد.',
        );
      }
    }
    rows.add(Map<String, Object?>.unmodifiable(entry));
  }
  return rows;
}

void _requireInteger(
  List<Map<String, Object?>> rows,
  String column,
  String label,
) {
  for (final row in rows) {
    final value = row[column];
    if (value != null && value is! int) {
      throw ValidationException(
        'پشتیبان در بخش $label ستون «$column» را عدد نگه نداشته است؛ '
        'بازیابی انجام نشد.',
      );
    }
  }
}

void _requireUnique(
  List<Map<String, Object?>> rows,
  String column,
  String label,
) {
  final seen = <Object?>{};
  for (final row in rows) {
    final value = row[column];
    if (value == null) continue;
    if (!seen.add(value)) {
      throw ValidationException(
        'پشتیبان دو ردیف $label با شناسهٔ یکسان $value دارد؛ '
        'بازیابی انجام نشد.',
      );
    }
  }
}

void _requireLessonLinks(
  List<Map<String, Object?>> lessons,
  List<Map<String, Object?>> reviews,
) {
  final lessonIds = <Object?>{
    for (final lesson in lessons)
      if (lesson['lesson_id'] != null) lesson['lesson_id'],
  };
  for (final review in reviews) {
    if (!lessonIds.contains(review['lesson_id'])) {
      throw const ValidationException(
        'پشتیبان مروری دارد که درسش در آن نیست؛ بازیابی انجام نشد.',
      );
    }
  }
}
