import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Watches [folderPath] (a folder Syncthing keeps in sync with the Windows
/// PC's Downloads folder) for a "Study OS" backup CSV newer than the last
/// one this service already imported.
///
/// This does NOT run in the background - Android kills background file
/// watching for battery reasons, and a real background service needs its
/// own permissions and setup. Instead, call [findNewBackupFile] on app
/// start and app resume (see HomeScreen). Since Syncthing itself keeps
/// syncing in the background regardless of whether this app is open, by
/// the time this app is opened the file is already there waiting - the
/// user never has to do anything by hand.
class AutoImportService {
  AutoImportService({required this.folderPath});

  /// Folder Syncthing writes into, e.g.
  /// `/storage/emulated/0/Download/StudyOS_Sync`. Must match the folder
  /// picked in the Syncthing Android app.
  final String folderPath;

  static const _lastPathKey = 'auto_import_last_path';
  static const _lastModifiedMsKey = 'auto_import_last_modified_ms';

  /// Returns the newest `study_os_backup*.csv` file in [folderPath] if it's
  /// newer than the last file this service imported, or null if there's
  /// nothing new (or the folder doesn't exist / isn't accessible yet, e.g.
  /// before storage permission is granted).
  Future<File?> findNewBackupFile() async {
    final dir = Directory(folderPath);
    if (!await dir.exists()) return null;

    File? latest;
    DateTime? latestModified;

    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last.toLowerCase();
      if (!name.startsWith('study_os_backup') || !name.endsWith('.csv')) {
        continue;
      }
      final modified = await entity.lastModified();
      if (latestModified == null || modified.isAfter(latestModified)) {
        latest = entity;
        latestModified = modified;
      }
    }
    if (latest == null || latestModified == null) return null;

    final prefs = await SharedPreferences.getInstance();
    final lastPath = prefs.getString(_lastPathKey);
    final lastModifiedMs = prefs.getInt(_lastModifiedMsKey);
    final alreadyImported =
        lastPath == latest.path &&
        lastModifiedMs != null &&
        latestModified.millisecondsSinceEpoch <= lastModifiedMs;

    return alreadyImported ? null : latest;
  }

  /// Records [file] as imported so the next [findNewBackupFile] call skips
  /// it unless it changes again. Call this only after a successful import.
  Future<void> markImported(File file) async {
    final modified = await file.lastModified();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastPathKey, file.path);
    await prefs.setInt(_lastModifiedMsKey, modified.millisecondsSinceEpoch);
  }
}
