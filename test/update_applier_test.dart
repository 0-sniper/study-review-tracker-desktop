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
    expect(scriptText, contains('Wait-Process -Id 4242'));
    expect(
      scriptText,
      contains(
        "Rename-Item -LiteralPath \$install -NewName (Split-Path -Leaf \$backup)",
      ),
    );
    expect(
      scriptText,
      contains(
        "Rename-Item -LiteralPath \$staging -NewName (Split-Path -Leaf \$install)",
      ),
    );
    expect(
      scriptText,
      contains(
        "Start-Process -FilePath (Join-Path \$install '$bundleExecutableName')",
      ),
    );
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
        r'Rename-Item -LiteralPath $backup -NewName (Split-Path -Leaf $install)',
      ),
    );
    expect(
      script,
      contains(r'Remove-Item -LiteralPath $backup -Recurse -Force'),
    );
    expect(script, contains(r'Remove-Item -LiteralPath $script -Force'));
  });
}
