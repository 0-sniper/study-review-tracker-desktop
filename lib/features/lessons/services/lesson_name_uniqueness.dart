import 'package:sqflite/sqflite.dart';

/// The longest lesson title the app's own editor accepts.
///
/// `LessonRepository.create/update` refuses anything longer, so a longer title
/// stored by another writer produces a row the user can open but cannot save:
/// every edit fails with «نام درس نباید بیشتر از ۲۰۰ نویسه باشد».
const int maxLessonNameLength = 200;

/// The one name rule for writers that receive a title from somewhere else -
/// an imported CSV, a backup file, another device - so what they store is a
/// name the app itself considers valid: trimmed, non-empty, and inside
/// [maxLessonNameLength].
///
/// The rule used to be copied per path: the import trimmed and cut, the backup
/// restore only trimmed, and cloud sync did neither. [fallback] is the path's
/// own placeholder wording for a blank title, and is used only when nothing is
/// left after trimming.
String normalizeLessonName(String? raw, String fallback) {
  final trimmed = (raw ?? '').trim();
  final base = trimmed.isEmpty ? fallback.trim() : trimmed;
  final fitted = _fit(base, maxLessonNameLength);
  // Cutting at the ceiling can leave the space the title was cut on, and the
  // editor trims on save - storing that space would rename the row the first
  // time someone opened and saved it.
  final result = fitted.trimRight();
  return result.isEmpty ? fallback.trim() : result;
}

/// The database's own case rule, for matching a received name against the
/// names already stored.
///
/// `lessons.name` is `COLLATE NOCASE`, and SQLite's NOCASE folds the 26 ASCII
/// uppercase letters and nothing else: it stores «Café» and «CAFÉ» as two
/// different lessons. Matching with Dart's `toLowerCase()` folds more (É/é,
/// Greek, Cyrillic) and merges lessons the index keeps apart.
String lessonNameKey(String name) => String.fromCharCodes([
      for (final unit in name.codeUnits)
        unit >= 0x41 && unit <= 0x5A ? unit + 0x20 : unit,
    ]);

/// [name] shortened to [maxUnits] UTF-16 units without splitting a surrogate
/// pair: the orphan half is not valid text, and SQLite would store a
/// replacement character in its place.
String _fit(String name, int maxUnits) {
  if (name.length <= maxUnits) return name;
  var end = maxUnits;
  final last = name.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end -= 1;
  return name.substring(0, end);
}

/// [name] plus [suffix], still inside [maxLessonNameLength]: shortening a long
/// title can create a collision it did not have before, and an unchecked
/// suffix would push it back over the ceiling the rule exists for.
String _withSuffix(String name, String suffix) {
  final room = maxLessonNameLength - suffix.length;
  if (room <= 0) return _fit(suffix.trim(), maxLessonNameLength);
  final base = _fit(name, room).trimRight();
  return base.isEmpty
      ? _fit(suffix.trim(), maxLessonNameLength)
      : '$base$suffix';
}

/// One lesson title no other row holds, for the paths that write a name that
/// came from somewhere else (a backup file, another device).
///
/// `lessons.name` is `COLLATE NOCASE UNIQUE` across tombstones too, so writing
/// a received title raw throws inside the apply transaction. Suffixing keeps
/// the record instead of discarding it or rolling the whole restore back.
///
/// Every candidate is checked, including the last resort, and every candidate
/// is kept inside [maxLessonNameLength]. The two copies of this search used to
/// stop at `(99)` and return an unchecked `(بازیابی)` or `(sync id)` name - a
/// lesson already holding exactly that name made the insert hit the index,
/// which rolled back the whole restore. The comparison uses the index's own
/// rule (`COLLATE NOCASE`) and excludes the record's own sync id, so a row
/// keeping its title is not a collision with itself.
///
/// Callers pass [normalizeLessonName]'s output; the fit here keeps the ceiling
/// a property of this function rather than of its call sites.
Future<String> uniqueLessonName(
  DatabaseExecutor db,
  String name,
  String syncId,
) async {
  Future<bool> isTaken(String candidate) async {
    final rows = await db.query(
      'lessons',
      columns: ['lesson_id'],
      where: 'name = ? COLLATE NOCASE AND sync_id IS NOT ?',
      whereArgs: [candidate, syncId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  final base = _fit(name.trim(), maxLessonNameLength);
  for (var suffix = 2; suffix < 100; suffix++) {
    final candidate = _withSuffix(base, ' ($suffix)');
    if (!await isTaken(candidate)) return candidate;
  }
  // Every friendly suffix is used. The record's own sync id is unique to the
  // row, and the tail below keeps checking the one case where another lesson's
  // title was written to look exactly like this tag.
  final tagged = _withSuffix(base, ' ($syncId)');
  if (!await isTaken(tagged)) return tagged;
  var suffix = 2;
  while (true) {
    final candidate = _withSuffix(tagged, ' ($suffix)');
    if (!await isTaken(candidate)) return candidate;
    suffix++;
  }
}
