/// Three-way merge of one synced record, field by field.
///
/// Sync used to compare whole records and replace the loser, so a device that
/// renamed a lesson and a device that put it in a category ended up with one of
/// the two edits gone. With the record's fields as they stood at the last
/// successful sync, each field can be attributed to the side that moved it, and
/// two edits to different fields both survive.
library;

enum SyncMergeOutcome {
  /// Neither side moved anything since the baseline.
  unchanged,

  /// Both sides moved, in different fields: every edit survives.
  merged,

  /// The same field moved differently on both sides. Something has to give,
  /// so the caller asks the person instead of choosing for them.
  conflict,
}

class SyncFieldMergeResult {
  const SyncFieldMergeResult({
    required this.outcome,
    required this.fields,
    required this.conflictingFields,
  });

  final SyncMergeOutcome outcome;

  /// The merged record. On [SyncMergeOutcome.conflict] the local value is kept
  /// for every field that conflicts, because nothing is replaced without
  /// approval.
  final Map<String, Object?> fields;

  /// The fields both sides edited differently, in a stable order.
  final List<String> conflictingFields;
}

/// Merges [local] and [remote] against their common ancestor [base].
SyncFieldMergeResult mergeSyncFields({
  required Map<String, Object?> base,
  required Map<String, Object?> local,
  required Map<String, Object?> remote,
}) {
  final keys = <String>{...base.keys, ...local.keys, ...remote.keys}.toList()
    ..sort();
  final fields = <String, Object?>{};
  final conflicts = <String>[];
  var moved = false;

  for (final key in keys) {
    final ancestor = base[key];
    final mine = local[key];
    final theirs = remote[key];

    if (mine == theirs) {
      // Same value on both sides - including both having cleared it.
      fields[key] = mine;
      continue;
    }
    moved = true;
    if (mine == ancestor) {
      // Only the other side touched this field.
      fields[key] = theirs;
    } else if (theirs == ancestor) {
      // Only this side touched it.
      fields[key] = mine;
    } else {
      conflicts.add(key);
      fields[key] = mine;
    }
  }

  final outcome = conflicts.isNotEmpty
      ? SyncMergeOutcome.conflict
      : moved
          ? SyncMergeOutcome.merged
          : SyncMergeOutcome.unchanged;

  return SyncFieldMergeResult(
    outcome: outcome,
    fields: fields,
    conflictingFields: conflicts,
  );
}
