import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/updates/services/update_applier.dart'
    as current;

const List<String> _requiredEntries = <String>[
  'StudyReviewTracker.exe',
  'flutter_windows.dll',
  'data/app.so',
  'data/icudtl.dat',
];

const String _menuLabel = 'تنظیمات و داده‌ها';
const String _compactMenuLabel = 'نمایش منو';
const String _updateMenuItem = 'بررسی به‌روزرسانی';
const String _downloadButton = 'دریافت نسخهٔ جدید';
const String _installButton = 'نصب به‌روزرسانی';
const String _retryButton = 'تلاش دوباره';
const String _newAppTitle = 'ردیاب مرور مطالعه';

String? _findCsc() {
  final systemRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  for (final candidate in <String>[
    '$systemRoot\\Microsoft.NET\\Framework64\\v4.0.30319\\csc.exe',
    '$systemRoot\\Microsoft.NET\\Framework\\v4.0.30319\\csc.exe',
  ]) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

String? _findUiaDirectory(String csc) {
  final systemRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final programFilesX86 =
      Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
  final cscDir = File(csc).parent.path;
  final candidates = <String>[
    '$cscDir\\WPF',
    '$systemRoot\\Microsoft.NET\\Framework64\\v4.0.30319\\WPF',
    '$systemRoot\\Microsoft.NET\\Framework\\v4.0.30319\\WPF',
    for (final version in <String>[
      'v4.8',
      'v4.7.2',
      'v4.7.1',
      'v4.7',
      'v4.6.2',
      'v4.6.1',
    ])
      '$programFilesX86\\Reference Assemblies\\Microsoft\\Framework\\.NETFramework\\$version\\WPF',
  ];
  for (final directory in candidates) {
    final sep = Platform.pathSeparator;
    final complete = <String>[
      'UIAutomationClient.dll',
      'UIAutomationTypes.dll',
      'WindowsBase.dll',
    ].every((name) => File('$directory$sep$name').existsSync());
    if (complete) return directory;
  }
  return null;
}

List<int> _pe([int length = 256]) {
  final bytes = Uint8List(length < 256 ? 256 : length);
  bytes[0] = 0x4D;
  bytes[1] = 0x5A;
  ByteData.sublistView(bytes).setUint32(0x3C, 0x80, Endian.little);
  bytes[0x80] = 0x50;
  bytes[0x81] = 0x45;
  return bytes;
}

Future<File> _download(String url, File target) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final request = await client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.userAgentHeader, 'StudyReviewTrackerTest');
    final response = await request.close();
    expect(response.statusCode, 200, reason: 'download $url');
    final sink = target.openWrite();
    await response.pipe(sink);
    await sink.close();
    return target;
  } finally {
    client.close(force: true);
  }
}

Map<String, List<int>> _fileEntries(File zip) {
  final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync(), verify: true);
  final out = <String, List<int>>{};
  for (final entry in archive) {
    if (!entry.isFile || entry.name.endsWith('/')) continue;
    out[entry.name] = List<int>.from(entry.content as List<int>);
  }
  return out;
}

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Map<String, String> _digests(Map<String, List<int>> bytes) => <String, String>{
      for (final entry in bytes.entries) entry.key: _sha(entry.value),
    };

Map<String, String> _treeDigests(Directory directory) {
  final out = <String, String>{};
  for (final file in directory.listSync(recursive: true).whereType<File>()) {
    final name = file.path
        .substring(directory.path.length + 1)
        .replaceAll(Platform.pathSeparator, '/');
    out[name] = _sha(file.readAsBytesSync());
  }
  return out;
}

bool _sameDigests(Map<String, String> left, Map<String, String> right) {
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (right[entry.key] != entry.value) return false;
  }
  return true;
}

Set<String> _namesIn(Directory directory) => directory
    .listSync()
    .map((entity) => entity.uri.pathSegments.where((s) => s.isNotEmpty).last)
    .toSet();

Future<File> _compileDriver(
  String csc,
  String uiaDirectory,
  Directory scratch,
) async {
  final sep = Platform.pathSeparator;
  final source = File('test/fixtures/old_updater_ui_driver.cs');
  expect(source.existsSync(), isTrue);
  final copied = File('${scratch.path}${sep}old_updater_ui_driver.cs')
    ..writeAsStringSync(source.readAsStringSync());
  final compiled = File('${scratch.path}${sep}old_updater_ui_driver.exe');
  final build = await Process.run(csc, <String>[
    '/nologo',
    '/target:exe',
    '/codepage:65001',
    '/out:${compiled.path}',
    '/r:$uiaDirectory\\UIAutomationClient.dll',
    '/r:$uiaDirectory\\UIAutomationTypes.dll',
    '/r:$uiaDirectory\\WindowsBase.dll',
    copied.path,
  ]);
  expect(
    build.exitCode,
    0,
    reason: 'csc driver build failed: ${build.stdout} ${build.stderr}',
  );
  expect(compiled.existsSync(), isTrue);
  return compiled;
}

/// Builds a transparent `powershell.exe` proxy for the old app's helper.
///
/// The real v1.5.38 executable starts its update helper with a detached
/// `powershell.exe` call. On the Windows test runner that direct detached
/// launch does not execute the generated script (the script and staging stay
/// untouched), while a normal Windows PowerShell launch of the same script
/// works. The proxy sits first on the old app's PATH, records the exact
/// arguments the old executable passes, and runs the same arguments with
/// Windows PowerShell. The old updater itself is not modified.
Future<File> _compileProxy(String csc, Directory scratch) async {
  final sep = Platform.pathSeparator;
  final source = File('test/fixtures/powershell_proxy.cs');
  expect(source.existsSync(), isTrue);
  final dir = Directory('${scratch.path}${sep}powershell_proxy')
    ..createSync(recursive: true);
  final compiled = File('${dir.path}${sep}powershell.exe');
  final copied = File('${scratch.path}${sep}powershell_proxy.cs')
    ..writeAsStringSync(source.readAsStringSync());
  final build = await Process.run(csc, <String>[
    '/nologo',
    '/target:exe',
    '/codepage:65001',
    '/out:${compiled.path}',
    copied.path,
  ]);
  expect(
    build.exitCode,
    0,
    reason: 'csc proxy build failed: ${build.stdout} ${build.stderr}',
  );
  return compiled;
}

Future<bool> _waitUntil(
  FutureOr<bool> Function() check, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await check()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return check();
}

Future<void> _deleteWithRetry(Directory directory) async {
  for (var attempt = 0; attempt < 30; attempt++) {
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
      return;
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
}

void main() {
  test(
    'the real published v1.5.38 executable upgrades a flat install through its update dialog',
    () async {
      final root = await Directory.systemTemp.createTemp('srt_legacy_exe');
      addTearDown(() => _deleteWithRetry(root));
      final sep = Platform.pathSeparator;
      final archives = Directory('${root.path}${sep}archives')
        ..createSync(recursive: true);

      final downloads = await Future.wait(<Future<File>>[
        _download(
          'https://github.com/0-sniper/study-review-tracker-desktop/'
          'releases/download/v1.5.38-58-ceaf19a/'
          'StudyReviewTracker-Windows-x64.zip',
          File('${archives.path}${sep}old-1.5.38.zip'),
        ),
        _download(
          'https://github.com/0-sniper/study-review-tracker-desktop/'
          'releases/latest/download/StudyReviewTracker-Windows-x64.zip',
          File('${archives.path}${sep}latest.zip'),
        ),
      ]);
      final oldEntries = _fileEntries(downloads[0]);
      expect(oldEntries.keys, containsAll(_requiredEntries));
      expect(oldEntries.keys.where((name) => name.startsWith('app/')), isEmpty);
      expect(
        current.looksLikePeImage(oldEntries['StudyReviewTracker.exe']!),
        isTrue,
      );

      final newEntries = _fileEntries(downloads[1]);
      final rootEntries = <String, List<int>>{};
      final appEntries = <String, List<int>>{};
      for (final entry in newEntries.entries) {
        if (entry.key.startsWith('app/')) {
          appEntries[entry.key.substring(4)] = entry.value;
        } else {
          rootEntries[entry.key] = entry.value;
        }
      }
      expect(rootEntries.keys, containsAll(_requiredEntries));
      expect(appEntries.keys, containsAll(_requiredEntries));
      expect(
        current.looksLikePeImage(appEntries['StudyReviewTracker.exe']!),
        isTrue,
      );

      if (!Platform.isWindows) {
        // Documented fallback: the published v1.5.38 executable is a Windows
        // PE and cannot run on this system. The real executable is launched
        // from the update dialog on Windows CI; here we still check the two
        // real published bundles have the flat and launcher layouts that the
        // upgrade depends on, including the root compatibility files.
        expect(
          current.looksLikePeImage(rootEntries['StudyReviewTracker.exe']!),
          isTrue,
        );
        expect(
          current.looksLikePeImage(rootEntries['flutter_windows.dll']!),
          isTrue,
        );
        expect(
          oldEntries['StudyReviewTracker.exe']!.length,
          greaterThan(100000),
        );
        return;
      }

      final csc = _findCsc();
      expect(csc, isNotNull, reason: 'csc.exe is required on Windows');
      final uiaDirectory = _findUiaDirectory(csc!);
      expect(
        uiaDirectory,
        isNotNull,
        reason: 'UIAutomationClient assemblies were not found',
      );

      // Build the old flat install exactly as 1.5.38 shipped it.
      final parent = Directory(
        <String>[
          root.path,
          'Ali Reza',
          'برنامه‌ها',
          "Legacy Upgrade [1405]'s",
        ].join(sep),
      )..createSync(recursive: true);
      final installName = "Study Review Tracker's [1405]";
      final install = Directory('${parent.path}$sep$installName')
        ..createSync(recursive: true);
      for (final entry in oldEntries.entries) {
        final file = File(
          '${install.path}$sep${entry.key.replaceAll('/', sep)}',
        );
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(entry.value);
      }
      final oldPlugin = File('${install.path}${sep}old_plugin.dll')
        ..writeAsBytesSync(_pe());
      final oldExe = File('${install.path}${sep}StudyReviewTracker.exe');
      expect(
        _sha(oldExe.readAsBytesSync()),
        _sha(oldEntries['StudyReviewTracker.exe']!),
      );

      // Save and restore a pre-existing download with the same asset name so
      // running the real old updater never destroys a user's file.
      final profile = Platform.environment['USERPROFILE']!;
      final downloadsDir = Directory('$profile\\Downloads');
      final downloadedZip = File(
        '${downloadsDir.path}\\StudyReviewTracker-Windows-x64.zip',
      );
      final downloadedPart = File('${downloadedZip.path}.part');
      final backupSuffix = '.srt-test-backup-$pid';
      final backupZip = File('${downloadedZip.path}$backupSuffix');
      final backupPart = File('${downloadedPart.path}$backupSuffix');
      if (await downloadedZip.exists()) {
        await downloadedZip.rename(backupZip.path);
      }
      if (await downloadedPart.exists()) {
        await downloadedPart.rename(backupPart.path);
      }

      try {
        final driver = await _compileDriver(csc, uiaDirectory!, root);
        final proxy = await _compileProxy(csc, root);
        final proxyLog = File('${root.path}${sep}proxy.log');
        final run = await Process.run(
          driver.path,
          <String>[
            oldExe.path,
            install.path,
            _menuLabel,
            _updateMenuItem,
            _downloadButton,
            _installButton,
            _retryButton,
            _newAppTitle,
            _compactMenuLabel,
            proxy.parent.path,
            proxyLog.path,
          ],
          workingDirectory: root.path,
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        ).timeout(const Duration(minutes: 8));
        var output = '${run.stdout}\n${run.stderr}';
        final proxyDeadline = DateTime.now().add(
          const Duration(seconds: 4),
        );
        while (!proxyLog.existsSync() &&
            DateTime.now().isBefore(proxyDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (proxyLog.existsSync()) {
          final log = proxyLog.readAsStringSync();
          expect(log, contains('CHILD_EXIT=0'));
          output += '\nPROXY_LOG:\n$log';
        }
        expect(
          run.exitCode,
          0,
          reason: 'the real old updater UI run failed:\n$output',
        );
        expect(output, contains('CLICKED_MENU=1'));
        expect(output, contains('CLICKED_UPDATE_ITEM=1'));
        expect(output, contains('CLICKED_DOWNLOAD=1'));
        expect(output, contains('CLICKED_INSTALL=1'));
        expect(output, contains('OLD_EXIT=0'));
        expect(output, contains('NEW_APP_PID='));
        expect(output, contains('NEW_WINDOW=$_newAppTitle'));

        final appDir = Directory('${install.path}${sep}app');
        final expectedRoot = <String>{
          'StudyReviewTracker.exe',
          'flutter_windows.dll',
          'data',
          'app',
        };
        final expectedAppDigests = _digests(appEntries);
        final cleaned = await _waitUntil(
          () async {
            if (!await install.exists()) return false;
            if (!await appDir.exists()) return false;
            if (_namesIn(install).difference(expectedRoot).isNotEmpty) {
              return false;
            }
            if (_namesIn(parent).difference(<String>{installName}).isNotEmpty) {
              return false;
            }
            return _sameDigests(_treeDigests(appDir), expectedAppDigests);
          },
          timeout: const Duration(seconds: 60),
        );
        expect(
          cleaned,
          isTrue,
          reason: 'the upgraded install still has leftovers or wrong contents: '
              'install=${_namesIn(install)} parent=${_namesIn(parent)} '
              'appFiles=${_treeDigests(appDir).length}',
        );

        expect(_namesIn(install), expectedRoot);
        expect(_namesIn(parent), <String>{installName});
        expect(await oldPlugin.exists(), isFalse);
        expect(_treeDigests(appDir), expectedAppDigests);
        expect(
          File('${install.path}${sep}StudyReviewTracker.exe').readAsBytesSync(),
          rootEntries['StudyReviewTracker.exe'],
        );
        expect(
          File('${install.path}${sep}flutter_windows.dll').readAsBytesSync(),
          rootEntries['flutter_windows.dll'],
        );
        for (final name in <String>['data/app.so', 'data/icudtl.dat']) {
          expect(
            File(
              '${install.path}$sep${name.replaceAll('/', sep)}',
            ).readAsBytesSync(),
            rootEntries[name],
            reason: name,
          );
        }

        final recovery =
            await const current.ZipUpdateApplier().recoverInterruptedApply(
          appDir,
        );
        expect(recovery.foundLeftovers, isFalse);
        expect(recovery.recovered, isFalse);
        expect(
          File('${install.path}${sep}StudyReviewTracker.exe').readAsBytesSync(),
          rootEntries['StudyReviewTracker.exe'],
        );
        expect(_treeDigests(appDir), expectedAppDigests);
      } finally {
        try {
          if (await downloadedZip.exists()) await downloadedZip.delete();
        } catch (_) {}
        try {
          if (await downloadedPart.exists()) await downloadedPart.delete();
        } catch (_) {}
        try {
          if (await backupZip.exists()) {
            await backupZip.rename(downloadedZip.path);
          }
        } catch (_) {}
        try {
          if (await backupPart.exists()) {
            await backupPart.rename(downloadedPart.path);
          }
        } catch (_) {}
      }
    },
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
