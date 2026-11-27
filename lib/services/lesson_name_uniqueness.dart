import 'package:sqflite/sqflite.dart';

/// One lesson title no other row holds, for the paths that write a name that
/// came from somewhere else (a backup file, another device).
///
/// `lessons.name` is `COLLATE NOCASE UNIQUE` across tombstones too, so writing
/// a received title raw throws inside the apply transaction. Suffixing keeps the
/// record instead of discarding it or rolling the whole restore back.
///
/// Every candidate is checked, including the last resort. The two copies of
/// this search used to stop at `(99)` and return an unchecked `(بازیابی)` or
/// `(sync id)` name - and a lesson already holding exactly that name made the
/// insert hit the index, which rolled back the whole restore. The comparison
/// also uses the index's own rule (`COLLATE NOCASE`, ASCII-only folding) and
/// excludes the record's own sync id, so a row keeping its title is not a
/// collision with itself.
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

  for (var suffix = 2; suffix < 100; suffix++) {
    final candidate = '$name ($suffix)';
    if (!await isTaken(candidate)) return candidate;
  }
  // Every friendly suffix is used. The record's own sync id is unique to the
  // row, and the tail below keeps checking the one case where another lesson's
  // title was written to look exactly like this tag.
  final tagged = '$name ($syncId)';
  if (!await isTaken(tagged)) return tagged;
  var suffix = 2;
  while (true) {
    final candidate = '$tagged ($suffix)';
    if (!await isTaken(candidate)) return candidate;
    suffix++;
  }
}
