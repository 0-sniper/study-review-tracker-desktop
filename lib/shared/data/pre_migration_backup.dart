import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../../core/logging/app_logger.dart';

/// The snapshot taken before a schema upgrade rewrites the user's only copy of
/// their data.
///
/// Every other backup in the app sits *inside* the database it protects, so a
/// migration bug that drops a column or renumbers a chain takes its own rescue
/// copy with it. This one is a plain file beside the database, taken while the
/// old shape is still on disk, with no dependency on the code that is about to
/// run: even a failed `onUpgrade` leaves the pre-upgrade file recoverable by
/// hand.
///
/// One copy per source version (`study_tracker.db.pre-v8.bak`), overwritten if
/// the upgrade is retried, so a file that fails to migrate every launch cannot
/// fill the disk with snapshots.
class PreMigrationBackup {
  const PreMigrationBackup._();

  /// Where the copy of a [version]-schemed file goes.
  static String copyPathFor(String path, int version) =>
      '$path.pre-v$version.bak';

  /// Copies [path] aside when it exists at a version older than [targetVersion].
  ///
  /// Returns the copy's path, or null when there is nothing to do: a missing
  /// file (first launch), a file already at [targetVersion], an empty database
  /// file, or one that cannot even be probed - the open path reports that last
  /// case with its own message.
  static Future<String?> copyIfUpgradePending({
    required DatabaseFactory factory,
    required String path,
    required int targetVersion,
  }) async {
    final source = File(path);
    if (!await source.exists()) return null;

    var storedVersion = 0;
    Database? probe;
    try {
      // A read-write open *without* a version neither creates nor upgrades
      // anything. Closing it checkpoints a write-ahead log left behind by a
      // crash, so the single file copied below is a consistent snapshot
      // instead of a main file missing its most recent pages.
      probe = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      storedVersion = await probe.getVersion();
    } catch (error) {
      AppLogger.instance
          .warning('Pre-upgrade database probe failed', error: error);
      return null;
    } finally {
      await probe?.close();
    }

    if (storedVersion <= 0 || storedVersion >= targetVersion) return null;

    final destination = copyPathFor(path, storedVersion);
    await source.copy(destination);
    // If a WAL survived the close (a persistent journal mode, or a sidecar the
    // platform kept), carry it too rather than shipping half a snapshot.
    for (final suffix in const ['-wal', '-shm']) {
      final sidecar = File('$path$suffix');
      if (await sidecar.exists()) await sidecar.copy('$destination$suffix');
    }
    AppLogger.instance.info('Pre-upgrade database copy: $destination');
    return destination;
  }
}
