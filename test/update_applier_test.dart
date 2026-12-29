import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/updates/services/update_applier.dart';

/// Minimal bytes with a DOS `MZ` header and a `PE\0\0` signature at 0x80.
List<int> _pe([int length = 256]) {
  final bytes = Uint8List(length < 256 ? 256 : length);
  bytes[0] = 0x4D;
  bytes[1] = 0x5A;
  ByteData.sublistView(bytes).setUint32(0x3C, 0x80, Endian.little);
  bytes[0x80] = 0x50;
  bytes[0x81] = 0x45;
  return bytes;
}

List<int> _zip(Map<String, List<int>> files) {
  final archive = Archive();
  files.forEach((name, data) {
    archive.addFile(ArchiveFile(name, data.length, data));
  });
  return ZipEncoder().encode(archive)!;
}

List<int> _storedZip(Map<String, List<int>> files) {
  final archive = Archive();
  files.forEach((name, data) {
    archive.addFile(
      ArchiveFile.noCompress(name, data.length, Uint8List.fromList(data)),
    );
  });
  return ZipEncoder().encode(archive)!;
}

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : crc >>> 1;
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// Writes a stored (uncompressed) ZIP by hand, so the test can contain two
/// entries with the same name; `Archive.addFile` replaces duplicates.
List<int> _rawStoredZip(List<(String, List<int>)> entries) {
  final out = BytesBuilder();
  void u16(int value) => out.add(<int>[value & 0xFF, (value >> 8) & 0xFF]);
  void u32(int value) => out.add(<int>[
        value & 0xFF,
        (value >> 8) & 0xFF,
        (value >> 16) & 0xFF,
        (value >> 24) & 0xFF,
      ]);
  final offsets = <int>[];
  final names = <List<int>>[];
  final crcs = <int>[];
  for (final (name, data) in entries) {
    offsets.add(out.length);
    final nameBytes = name.codeUnits;
    names.add(nameBytes);
    crcs.add(_crc32(data));
    u32(0x04034b50);
    u16(20);
    u16(0x0800);
    u16(0);
    u16(0);
    u16(0);
    u32(crcs.last);
    u32(data.length);
    u32(data.length);
    u16(nameBytes.length);
    u16(0);
    out.add(nameBytes);
    out.add(data);
  }
  final cdOffset = out.length;
  for (var i = 0; i < entries.length; i++) {
    final nameBytes = names[i];
    final size = entries[i].$2.length;
    u32(0x02014b50);
    u16(20);
    u16(20);
    u16(0x0800);
    u16(0);
    u16(0);
    u16(0);
    u32(crcs[i]);
    u32(size);
    u32(size);
    u16(nameBytes.length);
    u16(0);
    u16(0);
    u16(0);
    u16(0);
    u32(0);
    u32(offsets[i]);
    out.add(nameBytes);
  }
  final cdSize = out.length - cdOffset;
  u32(0x06054b50);
  u16(0);
  u16(0);
  u16(entries.length);
  u16(entries.length);
  u32(cdSize);
  u32(cdOffset);
  u16(0);
  return out.toBytes();
}

int _indexOf(List<int> haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return i;
  }
  return -1;
}

void _writeBundleDirectory(
  Directory directory, {
  String marker = 'StudyReviewTracker/1.5.33+53',
}) {
  _bundle(marker: marker).forEach((name, data) {
    final file = File('${directory.path}/$name');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(data);
  });
}

void _expectCompleteBundle(
  Directory directory, {
  String marker = 'StudyReviewTracker/1.5.33+53',
}) {
  _bundle(marker: marker).forEach((name, data) {
    final file = File('${directory.path}/$name');
    expect(file.existsSync(), isTrue, reason: name);
    expect(
      List<int>.from(file.readAsBytesSync()),
      List<int>.from(data),
      reason: name,
    );
  });
  expect(File('${directory.path}/old_plugin.dll').existsSync(), isFalse);
}

Map<String, List<int>> _bundle({
  String marker = 'StudyReviewTracker/1.5.33+53',
}) =>
    <String, List<int>>{
      bundleExecutableName: _pe(512),
      'flutter_windows.dll': _pe(1024),
      'data/app.so': marker.codeUnits,
      'data/icudtl.dat': List<int>.filled(64, 7),
      'data/flutter_assets/new_asset.txt': 'new asset'.codeUnits,
    };

/// A launcher-layout release archive: the stable launcher and small
/// compatibility stubs at the root, the real Flutter bundle under `app/`.
List<int> _launcherZip(Map<String, List<int>> appFiles) => _zip(
      <String, List<int>>{
        bundleExecutableName: _pe(640),
        'flutter_windows.dll': _pe(256),
        'data/app.so': 'root app stub'.codeUnits,
        'data/icudtl.dat': 'root icu stub'.codeUnits,
        for (final entry in appFiles.entries) 'app/${entry.key}': entry.value,
      },
    );

Set<String> _namesIn(Directory directory) => directory
    .listSync()
    .map((entity) => entity.uri.pathSegments.where((s) => s.isNotEmpty).last)
    .toSet();

void main() {
  late Directory root;
  late Directory install;
  late File archiveFile;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('srt_apply_test');
    install = Directory('${root.path}/Study')..createSync(recursive: true);
    File('${install.path}/$bundleExecutableName')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_pe(128));
    File('${install.path}/old_plugin.dll')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_pe());
    File('${install.path}/flutter_windows.dll').writeAsBytesSync(_pe(1024));
    File('${install.path}/data/icudtl.dat')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(64, 7));
    File('${install.path}/data/app.so')
      ..createSync(recursive: true)
      ..writeAsStringSync('StudyReviewTracker/1.5.32+52');
    File('${install.path}/data/flutter_assets/old_asset.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    Directory('${install.path}/old_folder').createSync(recursive: true);
    File('${install.path}/old_folder/leftover.txt').writeAsStringSync('x');
    archiveFile = File('${root.path}/StudyReviewTracker-Windows-x64.zip')
      ..writeAsBytesSync(_zip(_bundle()));
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('applies a bundle over the old installation and removes stale files',
      () async {
    File('${root.path}/keep.txt').writeAsStringSync('keep');
    final result = await const ZipUpdateApplier().apply(archiveFile, install);

    expect(result.deferred, isFalse);
    expect(result.appliedFiles, 5);
    expect(result.installDirectory.path, install.absolute.path);
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.33+53',
    );
    expect(
      File('${install.path}/$bundleExecutableName').readAsBytesSync(),
      _bundle()[bundleExecutableName],
    );
    expect(File('${install.path}/flutter_windows.dll').existsSync(), isTrue);
    expect(
      File('${install.path}/data/flutter_assets/new_asset.txt')
          .readAsStringSync(),
      'new asset',
    );
    expect(File('${install.path}/old_plugin.dll').existsSync(), isFalse);
    expect(
      File('${install.path}/data/flutter_assets/old_asset.txt').existsSync(),
      isFalse,
    );
    expect(Directory('${install.path}/old_folder').existsSync(), isFalse);
    expect(File('${root.path}/keep.txt').existsSync(), isTrue);
    expect(
      _namesIn(root),
      <String>{'Study', 'keep.txt', 'StudyReviewTracker-Windows-x64.zip'},
      reason: 'staging and backup folders must not remain',
    );
  });

  test('refuses entries that could land outside the installation', () async {
    for (final name in <String>[
      '../escape.txt',
      '/abs.txt',
      'data/../../escape.txt',
      'C:/evil.txt',
      r'..\escape.txt',
    ]) {
      final files = _bundle()..[name] = 'evil'.codeUnits;
      archiveFile.writeAsBytesSync(_zip(files));
      await expectLater(
        const ZipUpdateApplier().apply(archiveFile, install),
        throwsA(isA<UpdateApplyException>()),
        reason: name,
      );
      expect(File('${root.path}/escape.txt').existsSync(), isFalse);
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
    }
  });

  test('refuses incomplete, corrupt or non-PE bundles without touching the app',
      () async {
    final cases = <String, List<int>>{
      'missing app.so': _zip(_bundle()..remove('data/app.so')),
      'empty executable': _zip(
        _bundle()..[bundleExecutableName] = <int>[],
      ),
      'non-PE DLL': _zip(
        _bundle()..['broken.dll'] = 'not a dll'.codeUnits,
      ),
      'non-PE executable': _zip(
        _bundle()..[bundleExecutableName] = 'not an exe'.codeUnits,
      ),
      'corrupt archive': <int>[1, 2, 3, 4, 5, 6, 7, 8],
    };
    for (final entry in cases.entries) {
      archiveFile.writeAsBytesSync(entry.value);
      await expectLater(
        const ZipUpdateApplier().apply(archiveFile, install),
        throwsA(isA<UpdateApplyException>()),
        reason: entry.key,
      );
      expect(
        File('${install.path}/old_plugin.dll').existsSync(),
        isTrue,
        reason: entry.key,
      );
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
        reason: entry.key,
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
        reason: '${entry.key} left temporary files behind',
      );
    }
  });

  test('a missing installation folder or archive is refused', () async {
    await expectLater(
      const ZipUpdateApplier()
          .apply(archiveFile, Directory('${root.path}/none')),
      throwsA(isA<UpdateApplyException>()),
    );
    await expectLater(
      const ZipUpdateApplier().apply(
        File('${root.path}/missing.zip'),
        install,
      ),
      throwsA(isA<UpdateApplyException>()),
    );
  });

  test('a failed swap rolls back and removes the staging folder', () async {
    final applier = ZipUpdateApplier(
      beforeSwapIn: () async {
        final staging = root
            .listSync()
            .whereType<Directory>()
            .firstWhere((dir) => dir.path.contains('.staging-'));
        await staging.delete(recursive: true);
      },
    );
    await expectLater(
      applier.apply(archiveFile, install),
      throwsA(
        isA<UpdateApplyException>().having(
          (error) => error.message,
          'message',
          contains('نسخهٔ قبلی برگشت'),
        ),
      ),
    );
    expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.32+52',
    );
    expect(
      File('${install.path}/data/flutter_assets/new_asset.txt').existsSync(),
      isFalse,
    );
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('a deferred apply stages the bundle and starts the Windows helper',
      () async {
    String? executable;
    List<String>? arguments;
    String? workingDirectory;
    String? scriptText;
    String? scriptPath;
    final applier = ZipUpdateApplier(
      startHelper: (exe, args, cwd) async {
        executable = exe;
        arguments = args;
        workingDirectory = cwd;
        scriptPath = args[args.indexOf('-File') + 1];
        scriptText = File(scriptPath!).readAsStringSync();
      },
    );

    final result = await applier.applyAfterExit(
      archiveFile,
      install,
      processId: 4242,
    );

    expect(result.deferred, isTrue);
    expect(result.appliedFiles, 5);
    expect(executable, 'powershell.exe');
    expect(arguments, contains('-ExecutionPolicy'));
    expect(workingDirectory, root.path);
    expect(scriptPath, isNotNull);
    expect(
      File(scriptPath!).readAsBytesSync().take(3),
      <int>[0xEF, 0xBB, 0xBF],
      reason:
          'Windows PowerShell 5.1 needs the UTF-8 BOM for non-English paths',
    );
    expect(scriptText, contains("\$ErrorActionPreference = 'Stop'"));
    expect(scriptText, contains('Wait-Process -Id 4242'));
    expect(
      scriptText,
      contains(r'Move-DirectoryWithRetry -From $install -To $backup'),
    );
    expect(
      scriptText,
      contains(r'Move-DirectoryWithRetry -From $staging -To $install'),
    );
    expect(
      scriptText,
      contains(r'[System.IO.Directory]::Move($From, $To)'),
    );
    expect(
      scriptText,
      contains('New-Object System.Diagnostics.ProcessStartInfo'),
    );
    expect(
      scriptText,
      contains(
        "\$startInfo.FileName = [System.IO.Path]::Combine(\$install, '$bundleExecutableName')",
      ),
    );
    expect(scriptText, contains(r'$startInfo.WorkingDirectory = $install'));
    expect(
      scriptText,
      contains(r'$process = [System.Diagnostics.Process]::Start($startInfo)'),
    );
    expect(scriptText, contains(r'if ($null -eq $process)'));
    expect(scriptText, contains('function Test-InstallComplete'));
    expect(
      scriptText,
      isNot(contains('Start-Process')),
      reason: 'Start-Process treats brackets in a path as a wildcard',
    );
    expect(scriptText, isNot(contains('Join-Path')));
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.32+52',
      reason: 'the swap waits for the app to exit',
    );
    final staging = root
        .listSync()
        .whereType<Directory>()
        .firstWhere((dir) => dir.path.contains('.staging-'));
    expect(
      File('${staging.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.33+53',
    );
  });

  test('a helper that fails to start removes staging and the script', () async {
    final applier = ZipUpdateApplier(
      startHelper: (exe, args, cwd) async => throw StateError('no shell'),
    );
    await expectLater(
      applier.applyAfterExit(archiveFile, install, processId: 1),
      throwsA(isA<UpdateApplyException>()),
    );
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('the PE check accepts real headers and rejects broken images', () {
    expect(looksLikePeImage(_pe()), isTrue);
    expect(looksLikePeImage(<int>[0x4D, 0x5A]), isFalse);
    final wrongOffset = Uint8List.fromList(_pe());
    ByteData.sublistView(wrongOffset).setUint32(0x3C, 0x10000, Endian.little);
    expect(looksLikePeImage(wrongOffset), isFalse);
    final noSignature = Uint8List.fromList(_pe());
    noSignature[0x80] = 0;
    expect(looksLikePeImage(noSignature), isFalse);
    expect(looksLikePeImage(List<int>.filled(256, 0)), isFalse);
  });

  test('the Windows helper script quotes paths and rolls back', () {
    final script = buildWindowsApplyScript(
      installPath: r"C:\Apps\Study's",
      stagingPath: r'C:\Apps\.Study.staging-1',
      backupPath: r'C:\Apps\.Study.backup-1',
      scriptPath: r'C:\Apps\.Study.apply-1.ps1',
      processId: 4242,
    );
    expect(script, contains(r"$install = 'C:\Apps\Study''s'"));
    expect(script, contains('Wait-Process -Id 4242'));
    expect(
      script,
      contains(
        r'Move-DirectoryWithRetry -From $backup -To $install',
      ),
    );
    expect(
      script,
      contains(r'Remove-Item -LiteralPath $backup -Recurse -Force'),
    );
    expect(script, contains(r'Remove-Item -LiteralPath $script -Force'));
  });

  test(
      'the helper quotes spaces, non-English letters, apostrophes and brackets',
      () {
    const parent = r'C:\Users\Ali Reza\AppData\Local\Programs\برنامه‌ها';
    const installName = "Study Review Tracker's [1405]";
    final script = buildWindowsApplyScript(
      installPath: '$parent\\$installName',
      stagingPath: '$parent\\.$installName.staging-1',
      backupPath: '$parent\\.$installName.backup-1',
      scriptPath: '$parent\\.$installName.apply-1.ps1',
      processId: 4242,
    );
    expect(
      script,
      contains(
        "\$install = 'C:\\Users\\Ali Reza\\AppData\\Local\\Programs\\"
        "برنامه‌ها\\Study Review Tracker''s [1405]'",
      ),
    );
    expect(
      script,
      contains(
        "\$backup = 'C:\\Users\\Ali Reza\\AppData\\Local\\Programs\\"
        "برنامه‌ها\\.Study Review Tracker''s [1405].backup-1'",
      ),
    );
    expect(
      script,
      contains(
        "\$startInfo.FileName = [System.IO.Path]::Combine(\$install, '$bundleExecutableName')",
      ),
    );
    expect(
      script,
      contains(r'$process = [System.Diagnostics.Process]::Start($startInfo)'),
    );
    expect(script, contains(r'if ($null -eq $process)'));
    expect(script, isNot(contains('Start-Process')));
    expect(script, isNot(contains('Join-Path')));
    expect(script, isNot(contains('Rename-Item')));
    expect(script, isNot(contains('Split-Path')));
    expect(script, contains('function Move-DirectoryWithRetry'));
    expect(script, contains(r'[System.IO.Directory]::Move($From, $To)'));
    expect(script, contains('-le 40'));
    expect(script, contains('Start-Sleep -Milliseconds 500'));
    expect(script, contains("throw 'Update staging folder is incomplete.'"));
    expect(script, contains(r'Test-InstallComplete -Dir $staging'));
    expect(
      script,
      contains(r'Remove-Item -LiteralPath $install -Recurse -Force'),
    );
    expect(
      script,
      contains(r'Move-DirectoryWithRetry -From $backup -To $install'),
    );

    // The wait and staging check come first, then the old folder moves aside,
    // then the staged folder takes its place, then the new build starts and is
    // confirmed, and only then is the backup removed; the script removes
    // itself last.
    final wait = script.indexOf('Wait-Process -Id 4242');
    final validate = script.indexOf('Test-InstallComplete -Dir \$staging');
    final moveAside =
        script.indexOf(r'Move-DirectoryWithRetry -From $install -To $backup');
    final moveIn =
        script.indexOf(r'Move-DirectoryWithRetry -From $staging -To $install');
    final start = script.indexOf(r'[System.Diagnostics.Process]::Start');
    final finalBackupRemoval = script.lastIndexOf(
      r'Remove-Item -LiteralPath $backup -Recurse -Force',
    );
    final removeSelf =
        script.indexOf(r'Remove-Item -LiteralPath $script -Force');
    expect(wait, greaterThanOrEqualTo(0));
    expect(validate, greaterThan(wait));
    expect(moveAside, greaterThan(validate));
    expect(moveIn, greaterThan(moveAside));
    expect(start, greaterThan(moveIn));
    expect(finalBackupRemoval, greaterThan(start));
    expect(removeSelf, greaterThan(start));
  });

  test('staged files that do not match the archive are refused before swap',
      () async {
    for (final corrupt in <String>['truncated', 'changed']) {
      final applier = ZipUpdateApplier(
        writeFile: (file, bytes) async {
          if (file.path.endsWith('new_asset.txt')) {
            if (corrupt == 'truncated') {
              await file.writeAsBytes(
                bytes.sublist(0, bytes.length - 2),
                flush: true,
              );
            } else {
              final changed = List<int>.from(bytes)..[0] = bytes[0] ^ 0xFF;
              await file.writeAsBytes(changed, flush: true);
            }
          } else {
            await file.writeAsBytes(bytes, flush: true);
          }
        },
      );

      await expectLater(
        applier.apply(archiveFile, install),
        throwsA(
          isA<UpdateApplyException>().having(
            (error) => error.message,
            'message',
            contains('کامل روی دیسک نوشته نشدند'),
          ),
        ),
        reason: corrupt,
      );
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
        reason: '$corrupt write left staging behind',
      );
    }

    final result = await const ZipUpdateApplier().apply(archiveFile, install);
    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
  });

  test('applies into a folder with spaces, non-English letters and a quote',
      () async {
    final customRoot = Directory('${root.path}/Ali Reza/برنامه‌ها')
      ..createSync(recursive: true);
    final customInstall = Directory(
      "${customRoot.path}/Study Review Tracker's [1405]",
    )..createSync(recursive: true);
    File('${customInstall.path}/$bundleExecutableName')
        .writeAsBytesSync(_pe(128));
    File('${customInstall.path}/old_plugin.dll').writeAsBytesSync(_pe());
    File('${customInstall.path}/data/app.so')
      ..createSync(recursive: true)
      ..writeAsStringSync('StudyReviewTracker/1.5.32+52');

    final result =
        await const ZipUpdateApplier().apply(archiveFile, customInstall);

    expect(result.appliedFiles, 5);
    expect(
      File('${customInstall.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.33+53',
    );
    expect(File('${customInstall.path}/old_plugin.dll').existsSync(), isFalse);
    expect(
      File('${customInstall.path}/data/flutter_assets/new_asset.txt')
          .readAsStringSync(),
      'new asset',
    );
    expect(
      _namesIn(customRoot),
      <String>{"Study Review Tracker's [1405]"},
      reason: 'no staging or backup folder may stay beside the app',
    );
  });

  test('a retry recovers the previous app from a leftover backup', () async {
    // Simulates a crash after the old folder was moved aside but before the
    // staged folder took its place: only the backup and a stale staging and
    // script are left, and the installation folder is gone.
    await install.rename('${root.path}/.Study.backup-100');
    Directory('${root.path}/.Study.staging-100').createSync();
    File('${root.path}/.Study.staging-100/partial.txt').writeAsStringSync('x');
    File('${root.path}/.Study.apply-100.ps1').writeAsStringSync('# stale');
    expect(install.existsSync(), isFalse);

    final result = await const ZipUpdateApplier().apply(archiveFile, install);

    expect(result.appliedFiles, 5);
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.33+53',
    );
    expect(File('${install.path}/old_plugin.dll').existsSync(), isFalse);
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
      reason: 'stale staging, backup and script must be removed',
    );
  });

  test('a retry after a failed apply removes stale staging, backup and script',
      () async {
    Directory('${root.path}/.Study.staging-1').createSync();
    File('${root.path}/.Study.staging-1/partial.txt').writeAsStringSync('x');
    Directory('${root.path}/.Study.backup-1').createSync();
    File('${root.path}/.Study.backup-1/old.txt').writeAsStringSync('x');
    File('${root.path}/.Study.apply-1.ps1').writeAsStringSync('# stale');

    final result = await const ZipUpdateApplier().apply(archiveFile, install);

    expect(result.appliedFiles, 5);
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.33+53',
    );
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('a transiently locked folder is retried until the swap succeeds',
      () async {
    var lockedFailures = 0;
    final applier = ZipUpdateApplier(
      swapAttempts: 5,
      swapRetryDelay: const Duration(milliseconds: 1),
      renameDirectory: (source, newPath) async {
        if (source.path.contains('.staging-') &&
            newPath == install.absolute.path &&
            lockedFailures < 2) {
          lockedFailures++;
          throw const FileSystemException('locked by another process');
        }
        await source.rename(newPath);
      },
    );

    final result = await applier.apply(archiveFile, install);

    expect(result.appliedFiles, 5);
    expect(lockedFailures, 2);
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.33+53',
    );
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('a folder that stays locked gives up and leaves the old app intact',
      () async {
    var attempts = 0;
    final applier = ZipUpdateApplier(
      swapAttempts: 3,
      swapRetryDelay: const Duration(milliseconds: 1),
      renameDirectory: (source, newPath) async {
        if (newPath.contains('.backup-')) {
          attempts++;
          throw const FileSystemException('still locked');
        }
        await source.rename(newPath);
      },
    );

    await expectLater(
      applier.apply(archiveFile, install),
      throwsA(isA<UpdateApplyException>()),
    );
    expect(attempts, 3);
    expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.32+52',
    );
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('a deferred apply cleans leftovers from an earlier helper first',
      () async {
    Directory('${root.path}/.Study.staging-7').createSync();
    File('${root.path}/.Study.apply-7.ps1').writeAsStringSync('# stale');
    String? scriptPath;
    final applier = ZipUpdateApplier(
      startHelper: (exe, args, cwd) async {
        scriptPath = args[args.indexOf('-File') + 1];
      },
    );

    final result =
        await applier.applyAfterExit(archiveFile, install, processId: 99);

    expect(result.deferred, isTrue);
    expect(File('${root.path}/.Study.apply-7.ps1').existsSync(), isFalse);
    expect(
      Directory('${root.path}/.Study.staging-7').existsSync(),
      isFalse,
    );
    expect(scriptPath, isNotNull);
    expect(File(scriptPath!).existsSync(), isTrue);
  });

  test(
      'recovers a complete backup when the installation folder is half-written',
      () async {
    // A helper killed after moving the old folder aside and before removing
    // it, while a partial extraction left a half-written install folder.
    await install.rename('${root.path}/.Study.backup-200');
    install.createSync();
    File('${install.path}/$bundleExecutableName').writeAsBytesSync(_pe(256));
    File('${install.path}/data/app.so')
      ..createSync(recursive: true)
      ..writeAsStringSync('partial');
    Directory('${root.path}/.Study.staging-200').createSync();
    File('${root.path}/.Study.staging-200/partial.bin').writeAsStringSync('x');
    File('${root.path}/.Study.apply-200.ps1').writeAsStringSync('# killed');

    final result = await const ZipUpdateApplier().apply(archiveFile, install);

    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('promotes a complete staging folder when no backup exists', () async {
    await install.delete(recursive: true);
    final staging = Directory('${root.path}/.Study.staging-300')..createSync();
    _writeBundleDirectory(staging, marker: 'StudyReviewTracker/2.0.0+99');

    // With no backup, the complete staging app becomes the installation, and
    // a broken archive is then refused without losing that complete app.
    archiveFile.writeAsBytesSync(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
    await expectLater(
      const ZipUpdateApplier().apply(archiveFile, install),
      throwsA(
        isA<UpdateApplyException>().having(
          (error) => error.message,
          'message',
          contains('سالم نیست'),
        ),
      ),
    );
    _expectCompleteBundle(install, marker: 'StudyReviewTracker/2.0.0+99');
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );

    // The next attempt with the good archive is not blocked.
    archiveFile.writeAsBytesSync(_zip(_bundle()));
    final result = await const ZipUpdateApplier().apply(archiveFile, install);
    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('an interrupted helper with a broken archive still restores the old app',
      () async {
    await install.rename('${root.path}/.Study.backup-400');
    final staging = Directory('${root.path}/.Study.staging-400')..createSync();
    _writeBundleDirectory(staging);
    File('${root.path}/.Study.apply-400.ps1').writeAsStringSync('# killed');
    archiveFile.writeAsBytesSync(<int>[9, 8, 7, 6, 5, 4, 3, 2, 1]);

    await expectLater(
      const ZipUpdateApplier().apply(archiveFile, install),
      throwsA(isA<UpdateApplyException>()),
    );
    expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
    expect(
      File('${install.path}/data/app.so').readAsStringSync(),
      'StudyReviewTracker/1.5.32+52',
    );
    expect(File('${install.path}/flutter_windows.dll').existsSync(), isTrue);
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );

    archiveFile.writeAsBytesSync(_zip(_bundle()));
    final result = await const ZipUpdateApplier().apply(archiveFile, install);
    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  test('a disk-full write during extraction gives a clear Persian error',
      () async {
    for (final code in <int>[28, 112, 39]) {
      var writes = 0;
      final applier = ZipUpdateApplier(
        writeFile: (file, bytes) async {
          writes++;
          if (writes == 2) {
            throw FileSystemException(
              'No space left on device',
              file.path,
              OSError('No space left on device', code),
            );
          }
          await file.writeAsBytes(bytes, flush: true);
        },
      );

      await expectLater(
        applier.apply(archiveFile, install),
        throwsA(
          isA<UpdateApplyException>().having(
            (error) => error.message,
            'message',
            contains('فضای کافی'),
          ),
        ),
        reason: 'OS error $code',
      );
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
        reason: 'OS error $code left staging behind',
      );
    }

    final result = await const ZipUpdateApplier().apply(archiveFile, install);
    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
  });

  test(
      'a permission write failure during extraction gives a clear Persian error',
      () async {
    for (final code in <int>[13, 1, 30, 5]) {
      final applier = ZipUpdateApplier(
        writeFile: (file, bytes) async => throw FileSystemException(
          'Permission denied',
          file.path,
          OSError('Permission denied', code),
        ),
      );

      await expectLater(
        applier.apply(archiveFile, install),
        throwsA(
          isA<UpdateApplyException>().having(
            (error) => error.message,
            'message',
            contains('اجازهٔ نوشتن'),
          ),
        ),
        reason: 'OS error $code',
      );
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
        reason: 'OS error $code left staging behind',
      );
    }

    final result = await const ZipUpdateApplier().apply(archiveFile, install);
    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
  });

  test(
    'a read-only folder gives a Persian permission message and retry works',
    () async {
      Process.runSync('chmod', <String>['0555', root.path]);
      try {
        await expectLater(
          const ZipUpdateApplier().apply(archiveFile, install),
          throwsA(
            isA<UpdateApplyException>().having(
              (error) => error.message,
              'message',
              contains('اجازهٔ نوشتن'),
            ),
          ),
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.32+52',
        );
      } finally {
        Process.runSync('chmod', <String>['0755', root.path]);
      }
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
        reason: 'a failed extraction must not leave a staging folder',
      );

      final result = await const ZipUpdateApplier().apply(archiveFile, install);
      expect(result.appliedFiles, 5);
      _expectCompleteBundle(install);
    },
    skip: Platform.isWindows
        ? 'POSIX folder permissions are not enforced on Windows'
        : false,
  );

  test(
    'an unreadable archive gives a clear error and does not block a retry',
    () async {
      Process.runSync('chmod', <String>['0000', archiveFile.path]);
      try {
        await expectLater(
          const ZipUpdateApplier().apply(archiveFile, install),
          throwsA(
            isA<UpdateApplyException>().having(
              (error) => error.message,
              'message',
              contains('خوانده نشد'),
            ),
          ),
        );
      } finally {
        Process.runSync('chmod', <String>['0644', archiveFile.path]);
      }
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );

      final result = await const ZipUpdateApplier().apply(archiveFile, install);
      expect(result.appliedFiles, 5);
      _expectCompleteBundle(install);
    },
    skip: Platform.isWindows
        ? 'POSIX file permissions are not enforced on Windows'
        : false,
  );

  test('truncated, tampered or duplicate-entry archives are refused cleanly',
      () async {
    final valid = _zip(_bundle());
    final stored = _storedZip(_bundle());
    final at = _indexOf(stored, 'new asset'.codeUnits);
    expect(at, greaterThan(0));
    stored[at] = 'X'.codeUnits.first;
    final duplicate = _rawStoredZip(<(String, List<int>)>[
      for (final entry in _bundle().entries) (entry.key, entry.value),
      ('data/app.so', 'dup'.codeUnits),
    ]);
    final cases = <String, List<int>>{
      'truncated': valid.sublist(0, valid.length - 16),
      'tampered': stored,
      'duplicate': duplicate,
    };
    for (final entry in cases.entries) {
      archiveFile.writeAsBytesSync(entry.value);
      await expectLater(
        const ZipUpdateApplier().apply(archiveFile, install),
        throwsA(isA<UpdateApplyException>()),
        reason: entry.key,
      );
      expect(
        File('${install.path}/old_plugin.dll').existsSync(),
        isTrue,
        reason: entry.key,
      );
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
        reason: entry.key,
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
        reason: '${entry.key} left temporary files behind',
      );
    }

    archiveFile.writeAsBytesSync(valid);
    final result = await const ZipUpdateApplier().apply(archiveFile, install);
    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
  });

  test(
      'a failed rollback says the old copy is not intact and a retry restores it',
      () async {
    var restoreBlocked = true;
    final applier = ZipUpdateApplier(
      swapAttempts: 2,
      swapRetryDelay: const Duration(milliseconds: 1),
      beforeSwapIn: () async {
        final staging = root
            .listSync()
            .whereType<Directory>()
            .firstWhere((dir) => dir.path.contains('.staging-'));
        await staging.delete(recursive: true);
      },
      renameDirectory: (source, newPath) async {
        if (restoreBlocked && source.path.contains('.backup-')) {
          throw const FileSystemException('backup stays locked');
        }
        await source.rename(newPath);
      },
    );

    await expectLater(
      applier.apply(archiveFile, install),
      throwsA(
        isA<UpdateApplyException>().having(
          (error) => error.oldCopyIntact,
          'oldCopyIntact',
          isFalse,
        ),
      ),
    );
    expect(install.existsSync(), isFalse);
    final backups = root
        .listSync()
        .whereType<Directory>()
        .where((dir) => dir.path.contains('.backup-'))
        .toList();
    expect(backups, hasLength(1));

    restoreBlocked = false;
    final result = await const ZipUpdateApplier().apply(archiveFile, install);
    expect(result.appliedFiles, 5);
    _expectCompleteBundle(install);
    expect(
      _namesIn(root),
      <String>{'Study', archiveFile.uri.pathSegments.last},
    );
  });

  group('startup recovery', () {
    test('does nothing for a healthy install with no leftovers', () async {
      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(install);

      expect(result.installDirectory.path, install.absolute.path);
      expect(result.restoredFrom, UpdateRecoverySource.none);
      expect(result.removedLeftovers, 0);
      expect(result.recovered, isFalse);
      expect(result.foundLeftovers, isFalse);
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
    });

    test(
        'keeps the old app and removes staging and script left before the swap',
        () async {
      final staging = Directory('${root.path}/.Study.staging-500')
        ..createSync();
      _writeBundleDirectory(staging);
      final script = File('${root.path}/.Study.apply-500.ps1')
        ..writeAsStringSync('# killed before the swap');

      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(install);

      expect(result.restoredFrom, UpdateRecoverySource.none);
      expect(result.removedLeftovers, 2);
      expect(result.recovered, isFalse);
      expect(result.foundLeftovers, isTrue);
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(
        File('${install.path}/data/flutter_assets/new_asset.txt').existsSync(),
        isFalse,
      );
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
      expect(staging.existsSync(), isFalse);
      expect(script.existsSync(), isFalse);

      // Running startup recovery again changes nothing and is repeatable.
      final again =
          await const ZipUpdateApplier().recoverInterruptedApply(install);
      expect(again.restoredFrom, UpdateRecoverySource.none);
      expect(again.removedLeftovers, 0);
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
    });

    test(
        'keeps a complete new install and removes a leftover backup, staging '
        'and script', () async {
      await install.delete(recursive: true);
      install.createSync();
      _writeBundleDirectory(install);
      final backup = Directory('${root.path}/.Study.backup-600')..createSync();
      _writeBundleDirectory(backup, marker: 'StudyReviewTracker/1.5.32+52');
      final staging = Directory('${root.path}/.Study.staging-600')
        ..createSync();
      final script = File('${root.path}/.Study.apply-600.ps1')
        ..writeAsStringSync('# killed before cleanup');

      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(install);

      expect(result.restoredFrom, UpdateRecoverySource.none);
      expect(result.removedLeftovers, 3);
      expect(result.recovered, isFalse);
      expect(result.foundLeftovers, isTrue);
      _expectCompleteBundle(install);
      expect(backup.existsSync(), isFalse);
      expect(staging.existsSync(), isFalse);
      expect(script.existsSync(), isFalse);
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
    });

    test('restores the old app when the install is missing between moves',
        () async {
      final backup = Directory('${root.path}/.Study.backup-700');
      await install.rename(backup.path);
      final staging = Directory('${root.path}/.Study.staging-700')
        ..createSync();
      _writeBundleDirectory(staging);
      final script = File('${root.path}/.Study.apply-700.ps1')
        ..writeAsStringSync('# killed between the folder moves');
      expect(install.existsSync(), isFalse);

      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(install);

      expect(result.restoredFrom, UpdateRecoverySource.backup);
      expect(result.removedLeftovers, 2);
      expect(result.recovered, isTrue);
      expect(result.foundLeftovers, isTrue);
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(
        File('${install.path}/data/flutter_assets/old_asset.txt')
            .readAsStringSync(),
        'old',
      );
      expect(
        File('${install.path}/data/flutter_assets/new_asset.txt').existsSync(),
        isFalse,
      );
      expect(backup.existsSync(), isFalse);
      expect(staging.existsSync(), isFalse);
      expect(script.existsSync(), isFalse);
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );

      final again =
          await const ZipUpdateApplier().recoverInterruptedApply(install);
      expect(again.restoredFrom, UpdateRecoverySource.none);
      expect(again.removedLeftovers, 0);
    });

    test('restores the complete backup over a half-written install', () async {
      final backup = Directory('${root.path}/.Study.backup-710');
      await install.rename(backup.path);
      install.createSync();
      File('${install.path}/$bundleExecutableName').writeAsBytesSync(_pe(256));
      File('${install.path}/data/app.so')
        ..createSync(recursive: true)
        ..writeAsStringSync('partial');
      final staging = Directory('${root.path}/.Study.staging-710')
        ..createSync();
      _writeBundleDirectory(staging);
      final script = File('${root.path}/.Study.apply-710.ps1')
        ..writeAsStringSync('# killed between the folder moves');

      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(install);

      expect(result.restoredFrom, UpdateRecoverySource.backup);
      expect(result.removedLeftovers, 2);
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(File('${install.path}/flutter_windows.dll').existsSync(), isTrue);
      expect(backup.existsSync(), isFalse);
      expect(staging.existsSync(), isFalse);
      expect(script.existsSync(), isFalse);
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
    });

    test('promotes a complete staging folder when no backup survived',
        () async {
      await install.delete(recursive: true);
      final staging = Directory('${root.path}/.Study.staging-720')
        ..createSync();
      _writeBundleDirectory(staging, marker: 'StudyReviewTracker/2.0.0+99');
      final script = File('${root.path}/.Study.apply-720.ps1')
        ..writeAsStringSync('# killed between the folder moves');
      expect(install.existsSync(), isFalse);

      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(install);

      expect(result.restoredFrom, UpdateRecoverySource.staging);
      expect(result.removedLeftovers, 1);
      expect(result.recovered, isTrue);
      _expectCompleteBundle(install, marker: 'StudyReviewTracker/2.0.0+99');
      expect(staging.existsSync(), isFalse);
      expect(script.existsSync(), isFalse);
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
    });

    test('removes an incomplete staging folder and keeps the old app',
        () async {
      final staging = Directory('${root.path}/.Study.staging-730')
        ..createSync();
      File('${staging.path}/partial.bin').writeAsStringSync('x');
      final script = File('${root.path}/.Study.apply-730.ps1')
        ..writeAsStringSync('# killed during staging');

      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(install);

      expect(result.restoredFrom, UpdateRecoverySource.none);
      expect(result.removedLeftovers, 2);
      expect(result.recovered, isFalse);
      expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
      expect(
        File('${install.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(staging.existsSync(), isFalse);
      expect(script.existsSync(), isFalse);
      expect(
        _namesIn(root),
        <String>{'Study', archiveFile.uri.pathSegments.last},
      );
    });
  });

  group('launcher layout', () {
    late Directory layoutRoot;
    late Directory appDir;
    late File launcher;

    setUp(() {
      layoutRoot = Directory('${root.path}/Launcher')..createSync();
      launcher = File('${layoutRoot.path}/$bundleExecutableName')
        ..writeAsBytesSync(_pe(640));
      File('${layoutRoot.path}/flutter_windows.dll').writeAsBytesSync(_pe(256));
      File('${layoutRoot.path}/data/app.so')
        ..createSync(recursive: true)
        ..writeAsStringSync('root app stub');
      File('${layoutRoot.path}/data/icudtl.dat')
          .writeAsStringSync('root icu stub');
      appDir = Directory('${layoutRoot.path}/$launcherAppFolderName')
        ..createSync();
      _writeBundleDirectory(appDir, marker: 'StudyReviewTracker/1.5.32+52');
      File('${appDir.path}/old_plugin.dll').writeAsBytesSync(_pe());
      archiveFile.writeAsBytesSync(_launcherZip(_bundle()));
    });

    test('extracts only the app subtree and leaves the launcher in place',
        () async {
      final result = await const ZipUpdateApplier().apply(archiveFile, appDir);

      expect(result.appliedFiles, 5);
      expect(result.deferred, isFalse);
      expect(result.installDirectory.path, appDir.absolute.path);
      _expectCompleteBundle(appDir);
      expect(File('${appDir.path}/old_plugin.dll').existsSync(), isFalse);
      expect(
        File('${appDir.path}/flutter_windows.dll').readAsBytesSync(),
        _bundle()['flutter_windows.dll'],
      );
      expect(
        File('${appDir.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.33+53',
      );
      // The stable launcher and the root compatibility stubs are untouched.
      expect(launcher.readAsBytesSync(), _pe(640));
      expect(
        File('${layoutRoot.path}/flutter_windows.dll').readAsBytesSync(),
        _pe(256),
      );
      expect(
        _namesIn(layoutRoot),
        <String>{bundleExecutableName, 'flutter_windows.dll', 'data', 'app'},
        reason: 'no staging or backup may stay beside the app folder',
      );
    });

    test('refuses an incomplete launcher archive and keeps the old app',
        () async {
      final broken = _bundle()..remove('data/app.so');
      archiveFile.writeAsBytesSync(_launcherZip(broken));

      await expectLater(
        const ZipUpdateApplier().apply(archiveFile, appDir),
        throwsA(
          isA<UpdateApplyException>().having(
            (error) => error.message,
            'message',
            contains('کامل نیست'),
          ),
        ),
      );
      expect(
        File('${appDir.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(File('${appDir.path}/old_plugin.dll').existsSync(), isTrue);
      expect(launcher.readAsBytesSync(), _pe(640));
      expect(
        _namesIn(layoutRoot),
        <String>{bundleExecutableName, 'flutter_windows.dll', 'data', 'app'},
      );
    });

    test('deferred apply targets the app folder inside the launcher layout',
        () async {
      String? scriptPath;
      final applier = ZipUpdateApplier(
        startHelper: (executable, args, cwd) async {
          scriptPath = args[args.indexOf('-File') + 1];
        },
      );

      final result =
          await applier.applyAfterExit(archiveFile, appDir, processId: 77);

      expect(result.deferred, isTrue);
      expect(scriptPath, isNotNull);
      expect(scriptPath, startsWith(layoutRoot.path));
      expect(_baseNameForTest(scriptPath!), startsWith('.app.apply-'));
      expect(File(scriptPath!).existsSync(), isTrue);
      expect(launcher.existsSync(), isTrue);
      expect(
        _namesIn(layoutRoot),
        containsAll(<String>[
          bundleExecutableName,
          'flutter_windows.dll',
          'data',
          'app',
        ]),
      );
    });

    test('startup recovery restores the app folder beside an intact launcher',
        () async {
      // A crash between the two folder moves leaves `app` missing while the
      // launcher at the installation root is still there to start recovery.
      await appDir.rename('${layoutRoot.path}/.app.backup-900');
      final staging = Directory('${layoutRoot.path}/.app.staging-900')
        ..createSync();
      _writeBundleDirectory(staging, marker: 'StudyReviewTracker/1.5.33+53');
      File('${layoutRoot.path}/.app.apply-900.ps1')
          .writeAsStringSync('# killed between the folder moves');
      expect(appDir.existsSync(), isFalse);

      final result =
          await const ZipUpdateApplier().recoverInterruptedApply(appDir);

      expect(result.restoredFrom, UpdateRecoverySource.backup);
      expect(result.removedLeftovers, 2);
      expect(result.recovered, isTrue);
      expect(
        File('${appDir.path}/data/app.so').readAsStringSync(),
        'StudyReviewTracker/1.5.32+52',
      );
      expect(File('${appDir.path}/old_plugin.dll').existsSync(), isTrue);
      expect(launcher.readAsBytesSync(), _pe(640));
      expect(
        _namesIn(layoutRoot),
        <String>{bundleExecutableName, 'flutter_windows.dll', 'data', 'app'},
      );
    });
  });
}

String _baseNameForTest(String path) =>
    path.split(RegExp(r'[\\/]')).where((part) => part.isNotEmpty).last;
