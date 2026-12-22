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
/// On Windows the running app keeps its own executable and DLLs locked, so
/// [ZipUpdateApplier.applyAfterExit] stages the bundle and hands the folder
/// swap to a PowerShell helper that waits for the app to exit, swaps the
/// folders, restarts the new build and removes itself.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../../core/logging/app_logger.dart';

/// A failure with a Persian sentence the dialog can show as is.
class UpdateApplyException implements Exception {
  const UpdateApplyException(this.message);

  final String message;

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

/// The executable the build workflow packs at the root of the Windows bundle.
const String bundleExecutableName = 'StudyReviewTracker.exe';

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
}

/// Real applier for the Windows ZIP published by the build workflow.
class ZipUpdateApplier implements UpdateApplier {
  const ZipUpdateApplier({
    this.beforeSwapIn,
    this.startHelper,
  });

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
    final stamp = DateTime.now().microsecondsSinceEpoch;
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
      await script.writeAsString(text, flush: true);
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
    if (!await install.exists() ||
        await FileSystemEntity.isFile(install.path)) {
      throw const UpdateApplyException('پوشهٔ نصب برنامه پیدا نشد.');
    }
    final parent = install.parent;
    if (parent.path == install.path) {
      throw const UpdateApplyException('پوشهٔ نصب برنامه معتبر نیست.');
    }
    final installName = _baseName(install.path);
    if (installName.isEmpty) {
      throw const UpdateApplyException('پوشهٔ نصب برنامه معتبر نیست.');
    }

    final Archive decoded;
    try {
      decoded = ZipDecoder().decodeBytes(
        await archive.readAsBytes(),
        verify: true,
      );
    } catch (error) {
      AppLogger.instance
          .warning('Reading the update bundle failed', error: error);
      throw const UpdateApplyException(
        'فایل نسخهٔ جدید سالم نیست و باز نشد.',
      );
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
    for (final required in requiredBundleEntries) {
      final entry = byPath[required];
      if (entry == null || entry.isDirectory || entry.file.size <= 0) {
        throw const UpdateApplyException(
          'فایل نسخهٔ جدید کامل نیست و نصب نشد.',
        );
      }
    }

    final stamp = DateTime.now().microsecondsSinceEpoch;
    final staging = Directory(
      '${parent.path}${Platform.pathSeparator}.$installName.staging-$stamp',
    );
    final backup = Directory(
      '${parent.path}${Platform.pathSeparator}.$installName.backup-$stamp',
    );
    var files = 0;
    try {
      await staging.create(recursive: false);
      for (final entry in entries) {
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
        await target.writeAsBytes(data, flush: true);
        files++;
      }
    } on UpdateApplyException {
      await _discardStaging(staging);
      rethrow;
    } catch (error) {
      AppLogger.instance
          .warning('Extracting the update bundle failed', error: error);
      await _discardStaging(staging);
      throw const UpdateApplyException(
        'استخراج نسخهٔ جدید ناموفق بود و نسخهٔ قبلی دست‌نخورده ماند.',
      );
    }
    return _StagedBundle(
      install: install,
      staging: staging,
      backup: backup,
      installName: installName,
      files: files,
    );
  }

  /// Swaps the staged folder into the installation with the old folder kept
  /// as a backup until the new one is in place.
  Future<void> _swap(_StagedBundle staged) async {
    try {
      await staged.install.rename(staged.backup.path);
    } catch (error) {
      AppLogger.instance
          .warning('Moving the old installation aside failed', error: error);
      throw const UpdateApplyException(
        'جایگزینی نسخهٔ جدید ممکن نشد. برنامه را ببند و دوباره تلاش کن.',
      );
    }
    try {
      if (beforeSwapIn != null) await beforeSwapIn!();
      await staged.staging.rename(staged.install.path);
    } catch (error) {
      AppLogger.instance.warning(
        'Putting the new installation in place failed',
        error: error,
      );
      final restored = await _restoreBackup(staged);
      throw UpdateApplyException(
        restored
            ? 'جایگزینی نسخهٔ جدید ممکن نشد و نسخهٔ قبلی برگشت.'
            : 'جایگزینی نسخهٔ جدید ممکن نشد. برنامه را دوباره نصب کن.',
      );
    }
  }

  Future<bool> _restoreBackup(_StagedBundle staged) async {
    try {
      await staged.backup.rename(staged.install.path);
      return true;
    } catch (error) {
      AppLogger.instance
          .warning('Restoring the previous installation failed', error: error);
      return false;
    }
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
/// backup and itself. When the swap fails it puts the old folder back.
String buildWindowsApplyScript({
  required String installPath,
  required String stagingPath,
  required String backupPath,
  required String scriptPath,
  required int processId,
}) {
  String quote(String value) => "'${value.replaceAll("'", "''")}'";
  return '''
\$ErrorActionPreference = 'Stop'
\$install = ${quote(installPath)}
\$staging = ${quote(stagingPath)}
\$backup = ${quote(backupPath)}
\$script = ${quote(scriptPath)}
try {
  try { Wait-Process -Id $processId -Timeout 180 -ErrorAction SilentlyContinue } catch {}
  Start-Sleep -Milliseconds 800
  if (Test-Path -LiteralPath \$backup) { Remove-Item -LiteralPath \$backup -Recurse -Force }
  Rename-Item -LiteralPath \$install -NewName (Split-Path -Leaf \$backup)
  try {
    Rename-Item -LiteralPath \$staging -NewName (Split-Path -Leaf \$install)
  } catch {
    if (-not (Test-Path -LiteralPath \$install)) {
      Rename-Item -LiteralPath \$backup -NewName (Split-Path -Leaf \$install)
    }
    throw
  }
  try { Remove-Item -LiteralPath \$backup -Recurse -Force -ErrorAction SilentlyContinue } catch {}
  Start-Process -FilePath (Join-Path \$install '$bundleExecutableName') -WorkingDirectory \$install
} finally {
  Remove-Item -LiteralPath \$script -Force -ErrorAction SilentlyContinue
}
''';
}
