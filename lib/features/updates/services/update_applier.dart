/// Applies a downloaded release bundle to an installation folder.
///
/// Nothing on disk changes until the archive has been checked: every entry
/// must stay inside the bundle (no absolute paths, drive letters, `..`,
/// symlinks or duplicates), the files a runnable app needs must be present and
/// every executable and DLL must be a real PE image. The files are then
/// extracted into a staging folder beside the installation; only after the
/// whole bundle is on disk are the folders swapped, with the previous
/// installation kept as a backup until the swap succeeds. A failure rolls back
/// to the previous installation and removes the staging, backup and helper
/// script, so a failed apply leaves no half-installed app or temporary files.
///
/// Before a retry, leftovers of an interrupted apply are handled: when the
/// installation folder is gone but a backup folder survived, the newest backup
/// is moved back into place first; stale staging folders, backups and helper
/// scripts for this installation are removed so the retry starts clean.
///
/// Folder moves retry for a while on every retryable failure, because Windows
/// can keep an executable or DLL locked briefly after the app exits or while
/// another process still reads it.
///
/// On Windows the running app keeps its own executable and DLLs locked, so
/// [ZipUpdateApplier.applyAfterExit] stages the bundle and hands the folder
/// swap to a PowerShell helper that waits for the app to exit, retries the
/// folder moves until the lock is released, swaps the folders, restarts the
/// new build and removes itself. The script is written as UTF-8 with a BOM so
/// Windows PowerShell 5.1 reads paths with non-English letters correctly, and
/// every path is single-quoted with doubled apostrophes.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../../../core/logging/app_logger.dart';

const String _stagedMismatchMessage =
    'فایل‌های نسخهٔ جدید کامل روی دیسک نوشته نشدند و نصب انجام نشد. دوباره تلاش کن.';

/// A failure with a Persian sentence the dialog can show as is.
class UpdateApplyException implements Exception {
  const UpdateApplyException(this.message, {this.oldCopyIntact = true});

  final String message;

  /// False only when the previous installation is not in its folder any more
  /// (the swap could not be rolled back, or the folder was missing). The
  /// dialog must not claim the old copy is untouched in that case. Recovery
  /// on the next attempt restores a complete leftover backup when one exists.
  final bool oldCopyIntact;

  @override
  String toString() => 'UpdateApplyException: $message';
}

/// Result of a successful apply.
class UpdateApplyResult {
  const UpdateApplyResult({
    required this.installDirectory,
    required this.appliedFiles,
    this.deferred = false,
  });

  final Directory installDirectory;

  /// Number of files written from the bundle.
  final int appliedFiles;

  /// True when the swap is handed to a helper that runs after this process
  /// exits, because the running app keeps its files locked.
  final bool deferred;
}

/// Where a recovered installation was restored from.
enum UpdateRecoverySource {
  /// The installation folder was already complete; nothing was restored.
  none,

  /// A complete old copy was moved back from a leftover backup folder.
  backup,

  /// A complete new copy was moved in from a leftover staging folder because
  /// no complete backup was left.
  staging,
}

/// Result of [UpdateApplier.recoverInterruptedApply].
class UpdateRecoveryResult {
  const UpdateRecoveryResult({
    required this.installDirectory,
    this.restoredFrom = UpdateRecoverySource.none,
    this.removedLeftovers = 0,
  });

  final Directory installDirectory;

  /// Which copy was moved into the installation folder, if any.
  final UpdateRecoverySource restoredFrom;

  /// Number of staging folders, backups and helper scripts removed.
  final int removedLeftovers;

  /// True when a complete copy had to be moved into the installation folder.
  bool get recovered => restoredFrom != UpdateRecoverySource.none;

  /// True when an interrupted apply had left anything to clean or restore.
  bool get foundLeftovers => recovered || removedLeftovers > 0;
}

/// The executable the build workflow packs at the root of the Windows bundle.
const String bundleExecutableName = 'StudyReviewTracker.exe';

/// Folder inside the launcher layout that holds the versioned Flutter bundle.
///
/// The published ZIP keeps a stable launcher named [bundleExecutableName] at
/// the installation root and puts the real app in this `app/` folder. Updates
/// replace only this inner folder, so the launcher and the installation root
/// stay in place when a crash interrupts the swap; the launcher restores a
/// complete copy and starts the app on the next run.
const String launcherAppFolderName = 'app';

/// Files every published Windows bundle must carry and that must not be empty.
const List<String> requiredBundleEntries = <String>[
  bundleExecutableName,
  'flutter_windows.dll',
  'data/app.so',
  'data/icudtl.dat',
];

/// Applies a release bundle over an installation folder.
abstract interface class UpdateApplier {
  /// Replaces [installDirectory] with the bundle in [archive] now.
  Future<UpdateApplyResult> apply(File archive, Directory installDirectory);

  /// Stages [archive] beside [installDirectory] and starts a helper that swaps
  /// the folders after process [processId] exits. Used on Windows when the
  /// installation is the running app, whose files are locked.
  Future<UpdateApplyResult> applyAfterExit(
    File archive,
    Directory installDirectory, {
    required int processId,
  });

  /// Cleans up and repairs what an interrupted apply left beside
  /// [installDirectory]. Called on app startup so the app always starts from a
  /// complete copy, whether an old backup or a new staging folder is restored.
  Future<UpdateRecoveryResult> recoverInterruptedApply(
    Directory installDirectory,
  );
}

/// Real applier for the Windows ZIP published by the build workflow.
class ZipUpdateApplier implements UpdateApplier {
  const ZipUpdateApplier({
    this.beforeSwapIn,
    this.startHelper,
    this.renameDirectory,
    this.writeFile,
    this.swapAttempts = 30,
    this.swapRetryDelay = const Duration(milliseconds: 400),
  }) : assert(swapAttempts > 0);

  /// Hook called after the old installation was moved aside and before the
  /// staged folder takes its place. Tests use it to force a failed swap and
  /// check the rollback; production never sets it.
  final Future<void> Function()? beforeSwapIn;

  /// Starts the PowerShell helper. Tests replace it to inspect the generated
  /// script without a Windows shell.
  final Future<void> Function(
    String executable,
    List<String> arguments,
    String workingDirectory,
  )? startHelper;

  /// Folder move used by the swap. Tests replace it to simulate a folder that
  /// stays locked for a few attempts; production uses [Directory.rename].
  final Future<void> Function(Directory source, String newPath)?
      renameDirectory;

  /// Writes one staged file. Tests replace it to simulate a disk or permission
  /// failure in the middle of extraction; production writes the file itself.
  final Future<void> Function(File target, List<int> bytes)? writeFile;

  /// How many times a folder move is tried before giving up.
  final int swapAttempts;

  /// Delay between two folder-move attempts.
  final Duration swapRetryDelay;

  static int _sequence = 0;

  @override
  Future<UpdateApplyResult> apply(
    File archive,
    Directory installDirectory,
  ) async {
    final staged = await _stage(archive, installDirectory);
    try {
      await _swap(staged);
    } catch (error) {
      await _discardStaging(staged.staging);
      rethrow;
    }
    await _removeBackup(staged.backup);
    return UpdateApplyResult(
      installDirectory: staged.install,
      appliedFiles: staged.files,
    );
  }

  @override
  Future<UpdateApplyResult> applyAfterExit(
    File archive,
    Directory installDirectory, {
    required int processId,
  }) async {
    final staged = await _stage(archive, installDirectory);
    final parent = staged.install.parent;
    final stamp = _uniqueStamp();
    final separator = Platform.pathSeparator;
    final script = File(
      '${parent.path}$separator.${staged.installName}.apply-$stamp.ps1',
    );
    final text = buildWindowsApplyScript(
      installPath: staged.install.path,
      stagingPath: staged.staging.path,
      backupPath: staged.backup.path,
      scriptPath: script.path,
      processId: processId,
    );
    try {
      // Windows PowerShell 5.1 reads a script without a BOM in the active
      // ANSI code page, which corrupts non-English paths. The BOM makes it
      // read the file as UTF-8 on every supported PowerShell.
      await script.writeAsString('\uFEFF$text', flush: true);
      await (startHelper ?? _startDetached)(
        'powershell.exe',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          script.path,
        ],
        parent.path,
      );
    } catch (error) {
      AppLogger.instance.warning(
        'Starting the update helper failed',
        error: error,
      );
      await _discardStaging(staged.staging);
      try {
        if (await script.exists()) await script.delete();
      } catch (cleanupError) {
        AppLogger.instance.warning(
          'Removing the update helper script failed',
          error: cleanupError,
        );
      }
      throw const UpdateApplyException(
        'اجرای نصب‌کنندهٔ نسخهٔ جدید ممکن نشد. برنامه را ببند و دوباره تلاش کن.',
      );
    }
    return UpdateApplyResult(
      installDirectory: staged.install,
      appliedFiles: staged.files,
      deferred: true,
    );
  }

  @override
  Future<UpdateRecoveryResult> recoverInterruptedApply(
    Directory installDirectory,
  ) async {
    final install = installDirectory.absolute;
    final parent = install.parent;
    if (parent.path == install.path) {
      return UpdateRecoveryResult(installDirectory: install);
    }
    final installName = _baseName(install.path);
    if (installName.isEmpty) {
      return UpdateRecoveryResult(installDirectory: install);
    }
    return _recoverLeftovers(install, installName);
  }

  /// Validates [archive] and extracts it into a fresh staging folder beside
  /// [installDirectory]. Nothing in the installation changes here.
  Future<_StagedBundle> _stage(
    File archive,
    Directory installDirectory,
  ) async {
    if (!await archive.exists()) {
      throw const UpdateApplyException('فایل نسخهٔ جدید پیدا نشد.');
    }
    final install = installDirectory.absolute;
    final parent = install.parent;
    if (parent.path == install.path) {
      throw const UpdateApplyException('پوشهٔ نصب برنامه معتبر نیست.');
    }
    final installName = _baseName(install.path);
    if (installName.isEmpty) {
      throw const UpdateApplyException('پوشهٔ نصب برنامه معتبر نیست.');
    }

    await _recoverLeftovers(install, installName);
    if (!await install.exists() ||
        await FileSystemEntity.isFile(install.path)) {
      throw const UpdateApplyException(
        'پوشهٔ نصب برنامه پیدا نشد. اگر پوشه را جابه‌جا کرده‌ای آن را برگردان '
        'یا برنامه را دوباره نصب کن.',
        oldCopyIntact: false,
      );
    }

    final List<int> archiveBytes;
    try {
      archiveBytes = await archive.readAsBytes();
    } catch (error) {
      AppLogger.instance
          .warning('Reading the update bundle failed', error: error);
      throw const UpdateApplyException(
        'فایل نسخهٔ جدید خوانده نشد. اگر فایل باز یا فقط‌خواندنی است، '
        'دسترسی آن را بررسی کن و دوباره تلاش کن.',
      );
    }
    final Archive decoded;
    final decoder = ZipDecoder();
    try {
      decoded = decoder.decodeBytes(archiveBytes, verify: true);
    } catch (error) {
      AppLogger.instance
          .warning('Reading the update bundle failed', error: error);
      throw const UpdateApplyException(
        'فایل نسخهٔ جدید سالم نیست و باز نشد.',
      );
    }
    // `Archive.addFile` replaces an entry with the same name while decoding,
    // so a duplicate hidden in the archive would silently win over the first
    // one. Check the central-directory names before trusting the decoded
    // archive.
    final archiveNames = <String>{};
    for (final header in decoder.directory.fileHeaders) {
      final path = _safeEntryPath(header.filename);
      if (path.isEmpty) continue;
      if (!archiveNames.add(path)) {
        throw const UpdateApplyException('فایل نسخهٔ جدید ساختار درستی ندارد.');
      }
    }

    final entries = <_BundleEntry>[];
    final seen = <String>{};
    for (final file in decoded) {
      final path = _safeEntryPath(file.name);
      if (file.isSymbolicLink) {
        throw const UpdateApplyException('فایل نسخهٔ جدید ساختار درستی ندارد.');
      }
      final isDirectory = !file.isFile || file.name.endsWith('/');
      if (path.isEmpty) {
        if (isDirectory) continue;
        throw const UpdateApplyException('فایل نسخهٔ جدید ساختار درستی ندارد.');
      }
      if (!seen.add(path)) {
        throw const UpdateApplyException('فایل نسخهٔ جدید ساختار درستی ندارد.');
      }
      entries.add(_BundleEntry(path, file, isDirectory));
    }

    final byPath = <String, _BundleEntry>{
      for (final entry in entries) entry.path: entry,
    };
    // Newer releases ship the stable launcher at the ZIP root and the real
    // app under `app/`. Legacy bundles keep the app files at the root. Pick the
    // layout once, by the presence of the prefixed executable, and extract only
    // that app subtree so staging is always a complete bundle for the install
    // folder. Root stubs and the launcher are compatibility entries for older
    // updaters and are not copied into the app folder.
    final prefix =
        byPath['$launcherAppFolderName/$bundleExecutableName'] == null
            ? ''
            : '$launcherAppFolderName/';
    final bundleEntries = <_BundleEntry>[];
    for (final entry in entries) {
      if (prefix.isEmpty) {
        bundleEntries.add(entry);
      } else if (entry.path.startsWith(prefix)) {
        final stripped = entry.path.substring(prefix.length);
        if (stripped.isEmpty) continue;
        bundleEntries
            .add(_BundleEntry(stripped, entry.file, entry.isDirectory));
      }
    }
    final bundleByPath = <String, _BundleEntry>{
      for (final entry in bundleEntries) entry.path: entry,
    };
    for (final required in requiredBundleEntries) {
      final entry = bundleByPath[required];
      if (entry == null || entry.isDirectory || entry.file.size <= 0) {
        throw const UpdateApplyException(
          'فایل نسخهٔ جدید کامل نیست و نصب نشد.',
        );
      }
    }

    final stamp = _uniqueStamp();
    final staging = Directory(
      '${parent.path}${Platform.pathSeparator}.$installName.staging-$stamp',
    );
    final backup = Directory(
      '${parent.path}${Platform.pathSeparator}.$installName.backup-$stamp',
    );
    final written = <_StagedFile>[];
    var files = 0;
    try {
      await staging.create(recursive: false);
      for (final entry in bundleEntries) {
        final targetPath =
            '${staging.path}${Platform.pathSeparator}${entry.path.replaceAll('/', Platform.pathSeparator)}';
        if (entry.isDirectory) {
          await Directory(targetPath).create(recursive: true);
          continue;
        }
        final raw = entry.file.content;
        if (raw is! List<int>) {
          throw const UpdateApplyException(
            'فایل نسخهٔ جدید سالم نیست و باز نشد.',
          );
        }
        final data = raw is Uint8List ? raw : Uint8List.fromList(raw);
        entry.file.clear();
        final lower = entry.path.toLowerCase();
        if ((lower.endsWith('.dll') || entry.path == bundleExecutableName) &&
            !looksLikePeImage(data)) {
          throw const UpdateApplyException(
            'فایل اجرایی یا DLL نسخهٔ جدید سالم نیست.',
          );
        }
        final target = File(targetPath);
        await target.parent.create(recursive: true);
        final writer = writeFile;
        if (writer != null) {
          await writer(target, data);
        } else {
          await target.writeAsBytes(data, flush: true);
        }
        written.add(
          _StagedFile(entry.path, data.length, sha256.convert(data)),
        );
        files++;
      }
      // The archive is CRC-checked, but the copy on disk is what gets swapped
      // in. Check every staged file's size and SHA-256 against the archive
      // entry, so a short or corrupted write can never become the running
      // app.
      for (final expected in written) {
        final staged = File(
          '${staging.path}${Platform.pathSeparator}${expected.path.replaceAll('/', Platform.pathSeparator)}',
        );
        if (!await staged.exists() || await staged.length() != expected.size) {
          throw const UpdateApplyException(_stagedMismatchMessage);
        }
        final actual = await sha256.bind(staged.openRead()).first;
        if (actual != expected.digest) {
          throw const UpdateApplyException(_stagedMismatchMessage);
        }
      }
    } on UpdateApplyException {
      await _discardStaging(staging);
      rethrow;
    } catch (error) {
      AppLogger.instance
          .warning('Extracting the update bundle failed', error: error);
      await _discardStaging(staging);
      throw _writeFailure(error);
    }
    return _StagedBundle(
      install: install,
      staging: staging,
      backup: backup,
      installName: installName,
      files: files,
    );
  }

  /// Handles what an interrupted or failed earlier apply left beside the
  /// installation.
  ///
  /// A healthy installation is kept and every leftover is removed. When the
  /// installation is missing or incomplete (for example a helper was killed
  /// between moving the old folder aside and putting the new one in place),
  /// the newest complete backup is restored; if no backup is complete, the
  /// newest complete staging folder is promoted. Only then are the other
  /// staging folders, backups and helper scripts removed, so a crash during
  /// recovery cannot lose both copies of the app.
  Future<UpdateRecoveryResult> _recoverLeftovers(
    Directory install,
    String installName,
  ) async {
    final parent = install.parent;
    if (!await parent.exists()) {
      return UpdateRecoveryResult(installDirectory: install);
    }
    final stagingPrefix = '.$installName.staging-';
    final backupPrefix = '.$installName.backup-';
    final scriptPrefix = '.$installName.apply-';
    final leftovers = <FileSystemEntity>[];
    final backups = <Directory>[];
    final stagings = <Directory>[];
    await for (final entity in parent.list(followLinks: false)) {
      final name = _baseName(entity.path);
      if (entity is Directory && name.startsWith(stagingPrefix)) {
        leftovers.add(entity);
        stagings.add(entity);
      } else if (entity is Directory && name.startsWith(backupPrefix)) {
        leftovers.add(entity);
        backups.add(entity);
      } else if (entity is File &&
          name.startsWith(scriptPrefix) &&
          name.endsWith('.ps1')) {
        leftovers.add(entity);
      }
    }
    if (leftovers.isEmpty) {
      return UpdateRecoveryResult(installDirectory: install);
    }

    int compareNewest(FileSystemEntity a, FileSystemEntity b) {
      final byTime = _modifiedAt(b).compareTo(_modifiedAt(a));
      if (byTime != 0) return byTime;
      return _baseName(b.path).compareTo(_baseName(a.path));
    }

    var restoredFrom = UpdateRecoverySource.none;
    if (!await _looksLikeHealthyInstall(install)) {
      backups.sort(compareNewest);
      stagings.sort(compareNewest);
      // Restoring a complete old backup is preferred over promoting the fresh
      // staging folder: if the new archive turns out to be broken, the user is
      // still left with the complete previous app.
      Directory? chosen;
      for (final candidate in <Directory>[...backups, ...stagings]) {
        if (await _looksLikeHealthyInstall(candidate)) {
          chosen = candidate;
          break;
        }
      }
      if (chosen != null) {
        try {
          if (await FileSystemEntity.isFile(install.path)) {
            await File(install.path).delete();
          } else if (await install.exists()) {
            await install.delete(recursive: true);
          }
          await _renameWithRetry(chosen, install.path);
          leftovers.remove(chosen);
          restoredFrom = backups.contains(chosen)
              ? UpdateRecoverySource.backup
              : UpdateRecoverySource.staging;
        } catch (error) {
          AppLogger.instance.warning(
            'Restoring a complete copy of the app from a leftover folder failed',
            error: error,
          );
          throw const UpdateApplyException(
            'بازیابی نسخهٔ سالم برنامه از پوشهٔ باقی‌مانده ممکن نشد. '
            'دسترسی پوشهٔ نصب را بررسی کن و دوباره تلاش کن.',
            oldCopyIntact: false,
          );
        }
      }
    }

    var removed = 0;
    for (final entity in leftovers) {
      try {
        if (entity is Directory) {
          if (await entity.exists()) {
            await entity.delete(recursive: true);
            removed++;
          }
        } else if (await entity.exists()) {
          await entity.delete();
          removed++;
        }
      } catch (error) {
        AppLogger.instance.warning(
          'Removing a leftover from a previous update failed',
          error: error,
        );
        throw const UpdateApplyException(
          'پاک کردن باقی‌ماندهٔ نصب قبلی ممکن نشد. برنامه را ببند و دوباره تلاش کن.',
        );
      }
    }
    return UpdateRecoveryResult(
      installDirectory: install,
      restoredFrom: restoredFrom,
      removedLeftovers: removed,
    );
  }

  /// Whether [directory] is a complete runnable installation: every required
  /// bundle entry exists and is not empty, and every executable or DLL in it
  /// has a valid PE header. Used to tell a half-written folder left by a
  /// crash from a complete copy that is safe to restore.
  Future<bool> _looksLikeHealthyInstall(Directory directory) async {
    try {
      if (!await directory.exists()) return false;
      final separator = Platform.pathSeparator;
      for (final required in requiredBundleEntries) {
        final file = File(
          '${directory.path}$separator${required.replaceAll('/', separator)}',
        );
        if (!await file.exists() || await file.length() <= 0) return false;
        final lower = required.toLowerCase();
        if ((lower.endsWith('.dll') || required == bundleExecutableName) &&
            !looksLikePeImage(await file.readAsBytes())) {
          return false;
        }
      }
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        if (lower.endsWith('.dll') || lower.endsWith('.exe')) {
          if (!looksLikePeImage(await entity.readAsBytes())) return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Maps a failed write during extraction to a clear Persian sentence.
  UpdateApplyException _writeFailure(Object error) {
    if (error is FileSystemException) {
      final code = error.osError?.errorCode;
      // ENOSPC (Linux/macOS), ERROR_DISK_FULL and ERROR_HANDLE_DISK_FULL
      // (Windows).
      if (code == 28 || code == 112 || code == 39) {
        return const UpdateApplyException(
          'فضای کافی روی دیسک برای نصب نسخهٔ جدید وجود ندارد. فضای دیسک را '
          'آزاد کن و دوباره تلاش کن.',
        );
      }
      // EACCES/EPERM/EROFS (Linux/macOS), ERROR_ACCESS_DENIED (Windows).
      if (code == 13 || code == 1 || code == 30 || code == 5) {
        return const UpdateApplyException(
          'اجازهٔ نوشتن در پوشهٔ نصب وجود ندارد. فقط‌خواندنی نبودن پوشه و '
          'فایل‌ها را بررسی کن و دوباره تلاش کن.',
        );
      }
    }
    return const UpdateApplyException(
      'استخراج نسخهٔ جدید ناموفق بود و نسخهٔ قبلی دست‌نخورده ماند.',
    );
  }

  DateTime _modifiedAt(FileSystemEntity entity) {
    try {
      return entity.statSync().modified;
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  /// Swaps the staged folder into the installation with the old folder kept
  /// as a backup until the new one is in place.
  Future<void> _swap(_StagedBundle staged) async {
    try {
      await _renameWithRetry(staged.install, staged.backup.path);
    } catch (error) {
      AppLogger.instance
          .warning('Moving the old installation aside failed', error: error);
      throw const UpdateApplyException(
        'جایگزینی نسخهٔ جدید ممکن نشد. برنامه را ببند و دوباره تلاش کن.',
      );
    }
    try {
      if (beforeSwapIn != null) await beforeSwapIn!();
      await _renameWithRetry(staged.staging, staged.install.path);
    } catch (error) {
      AppLogger.instance.warning(
        'Putting the new installation in place failed',
        error: error,
      );
      final restored = await _restoreBackup(staged);
      throw UpdateApplyException(
        restored
            ? 'جایگزینی نسخهٔ جدید ممکن نشد و نسخهٔ قبلی برگشت.'
            : 'جایگزینی نسخهٔ جدید ممکن نشد.',
        oldCopyIntact: restored,
      );
    }
  }

  Future<bool> _restoreBackup(_StagedBundle staged) async {
    try {
      await _renameWithRetry(staged.backup, staged.install.path);
      return true;
    } catch (error) {
      AppLogger.instance
          .warning('Restoring the previous installation failed', error: error);
      return false;
    }
  }

  /// Moves [source] to [newPath], retrying while the folder stays locked.
  ///
  /// Windows keeps executables and DLLs locked briefly after a process exits
  /// and while antivirus or indexing tools read them. A single failed rename
  /// would otherwise abort an apply that would succeed a moment later.
  Future<void> _renameWithRetry(Directory source, String newPath) async {
    Object? lastError;
    StackTrace? lastStack;
    for (var attempt = 1; attempt <= swapAttempts; attempt++) {
      try {
        final override = renameDirectory;
        if (override != null) {
          await override(source, newPath);
        } else {
          await source.rename(newPath);
        }
        return;
      } catch (error, stack) {
        lastError = error;
        lastStack = stack;
        if (attempt < swapAttempts) {
          await Future<void>.delayed(swapRetryDelay);
        }
      }
    }
    Error.throwWithStackTrace(lastError!, lastStack!);
  }

  Future<void> _removeBackup(Directory backup) async {
    try {
      if (await backup.exists()) await backup.delete(recursive: true);
    } catch (error) {
      AppLogger.instance.warning(
        'Removing the previous installation copy failed',
        error: error,
      );
    }
  }

  Future<void> _discardStaging(Directory staging) async {
    try {
      if (await staging.exists()) await staging.delete(recursive: true);
    } catch (error) {
      AppLogger.instance
          .warning('Removing the update staging folder failed', error: error);
    }
  }

  static String _uniqueStamp() {
    _sequence++;
    return '${DateTime.now().microsecondsSinceEpoch}-$_sequence';
  }

  static Future<void> _startDetached(
    String executable,
    List<String> arguments,
    String workingDirectory,
  ) async {
    await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      mode: ProcessStartMode.detached,
    );
  }
}

class _StagedFile {
  const _StagedFile(this.path, this.size, this.digest);

  final String path;
  final int size;
  final Digest digest;
}

class _StagedBundle {
  const _StagedBundle({
    required this.install,
    required this.staging,
    required this.backup,
    required this.installName,
    required this.files,
  });

  final Directory install;
  final Directory staging;
  final Directory backup;
  final String installName;
  final int files;
}

class _BundleEntry {
  const _BundleEntry(this.path, this.file, this.isDirectory);

  final String path;
  final ArchiveFile file;
  final bool isDirectory;
}

String _baseName(String path) {
  var text = path;
  while (text.length > 1 && (text.endsWith('/') || text.endsWith(r'\'))) {
    text = text.substring(0, text.length - 1);
  }
  final parts = text.split(RegExp(r'[\\/]'));
  return parts.isEmpty ? '' : parts.last;
}

/// Checks one archive entry name and returns it with `/` separators, or throws
/// when the entry could land outside the staging folder.
String _safeEntryPath(String raw) {
  const bad = UpdateApplyException('فایل نسخهٔ جدید ساختار درستی ندارد.');
  final normalized = raw.replaceAll(r'\', '/');
  if (normalized.isEmpty) return '';
  if (normalized.startsWith('/')) throw bad;
  if (RegExp(r'^[A-Za-z]:').hasMatch(normalized)) throw bad;
  final segments = normalized.split('/');
  final clean = <String>[];
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    if (segment.isEmpty) {
      if (i == segments.length - 1) continue;
      throw bad;
    }
    if (segment == '.' || segment == '..') throw bad;
    if (segment.contains(':')) throw bad;
    clean.add(segment);
  }
  return clean.join('/');
}

/// Whether [bytes] start with a DOS `MZ` header and a valid `PE\0\0` signature.
///
/// A truncated or corrupted DLL would still extract and only fail when the new
/// build starts, so the applier refuses such a bundle before swapping folders.
bool looksLikePeImage(List<int> bytes) {
  if (bytes.length < 0x40 || bytes[0] != 0x4D || bytes[1] != 0x5A) {
    return false;
  }
  final data = ByteData.sublistView(
    bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
  );
  final offset = data.getUint32(0x3C, Endian.little);
  if (offset < 0x40 || offset + 4 > bytes.length) return false;
  return bytes[offset] == 0x50 &&
      bytes[offset + 1] == 0x45 &&
      bytes[offset + 2] == 0x00 &&
      bytes[offset + 3] == 0x00;
}

/// The PowerShell helper run after the app exits on Windows.
///
/// It waits for the old process, moves the old folder to the backup name,
/// moves the staged folder into place, restarts the executable and removes the
/// backup and itself. When the swap fails it puts the old folder back. Every
/// folder move retries for up to [swapAttempts] times with a pause of
/// [swapDelayMilliseconds] between tries, because Windows can keep the
/// executable and DLLs locked briefly after the process ends.
///
/// Paths are passed with single quotes and every apostrophe doubled. The
/// script uses `[System.IO.Directory]::Move`, `[System.IO.Path]::Combine` and
/// `ProcessStartInfo` so brackets, apostrophes, spaces and non-English letters
/// in a folder name are taken literally instead of being parsed as PowerShell
/// wildcards (`Start-Process` and `Join-Path` resolved `[1405]` as a wildcard
/// pattern and refused to start the new build).
String buildWindowsApplyScript({
  required String installPath,
  required String stagingPath,
  required String backupPath,
  required String scriptPath,
  required int processId,
  int swapAttempts = 40,
  int swapDelayMilliseconds = 500,
}) {
  String quote(String value) => "'${value.replaceAll("'", "''")}'";
  return '''
\$ErrorActionPreference = 'Stop'
\$install = ${quote(installPath)}
\$staging = ${quote(stagingPath)}
\$backup = ${quote(backupPath)}
\$script = ${quote(scriptPath)}
function Move-DirectoryWithRetry {
  param([string]\$From, [string]\$To)
  \$last = \$null
  for (\$i = 1; \$i -le $swapAttempts; \$i++) {
    try {
      [System.IO.Directory]::Move(\$From, \$To)
      return
    } catch {
      \$last = \$_
      Start-Sleep -Milliseconds $swapDelayMilliseconds
    }
  }
  throw \$last
}
function Test-InstallComplete {
  param([string]\$Dir)
  if (-not [System.IO.Directory]::Exists(\$Dir)) { return \$false }
  \$files = @(
    [System.IO.Path]::Combine(\$Dir, '$bundleExecutableName'),
    [System.IO.Path]::Combine(\$Dir, 'flutter_windows.dll'),
    [System.IO.Path]::Combine(\$Dir, 'data', 'app.so'),
    [System.IO.Path]::Combine(\$Dir, 'data', 'icudtl.dat')
  )
  foreach (\$entry in \$files) {
    if (-not [System.IO.File]::Exists(\$entry)) { return \$false }
    if (([System.IO.FileInfo]::new(\$entry)).Length -le 0) { return \$false }
  }
  return \$true
}
\$newInPlace = \$false
try {
  try { Wait-Process -Id $processId -Timeout 180 -ErrorAction SilentlyContinue } catch {}
  Start-Sleep -Milliseconds 800
  if (-not (Test-InstallComplete -Dir \$staging)) { throw 'Update staging folder is incomplete.' }
  if (-not [System.IO.Directory]::Exists(\$install)) { throw 'Update installation folder is missing.' }
  if ([System.IO.Directory]::Exists(\$backup)) { Remove-Item -LiteralPath \$backup -Recurse -Force }
  Move-DirectoryWithRetry -From \$install -To \$backup
  try {
    Move-DirectoryWithRetry -From \$staging -To \$install
    \$newInPlace = \$true
  } catch {
    if (-not [System.IO.Directory]::Exists(\$install)) {
      try { Move-DirectoryWithRetry -From \$backup -To \$install } catch {}
    }
    throw
  }
  try {
    \$startInfo = New-Object System.Diagnostics.ProcessStartInfo
    \$startInfo.FileName = [System.IO.Path]::Combine(\$install, '$bundleExecutableName')
    \$startInfo.WorkingDirectory = \$install
    \$startInfo.UseShellExecute = \$false
    \$process = [System.Diagnostics.Process]::Start(\$startInfo)
    if (\$null -eq \$process) { throw 'Starting the new build failed.' }
  } catch {
    try { Remove-Item -LiteralPath \$install -Recurse -Force } catch {}
    if (-not [System.IO.Directory]::Exists(\$install)) {
      try {
        Move-DirectoryWithRetry -From \$backup -To \$install
        \$newInPlace = \$false
      } catch {}
    }
    throw
  }
  try { Remove-Item -LiteralPath \$backup -Recurse -Force -ErrorAction SilentlyContinue } catch {}
} catch {
  try {
    if ([System.IO.Directory]::Exists(\$staging)) {
      Remove-Item -LiteralPath \$staging -Recurse -Force -ErrorAction SilentlyContinue
    }
  } catch {}
  if (-not \$newInPlace -and [System.IO.Directory]::Exists(\$backup)) {
    if (Test-InstallComplete -Dir \$install) {
      try { Remove-Item -LiteralPath \$backup -Recurse -Force -ErrorAction SilentlyContinue } catch {}
    }
  }
  throw
} finally {
  Remove-Item -LiteralPath \$script -Force -ErrorAction SilentlyContinue
}
''';
}
