import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/updates/services/update_applier.dart'
    as current;

import 'fixtures/legacy_update_applier_1538.dart' as legacy;

String? _findPowerShell() {
  if (Platform.isWindows) {
    final result = Process.runSync('where', <String>['powershell.exe']);
    if (result.exitCode == 0) return 'powershell.exe';
    return null;
  }
  final fromEnv = Platform.environment['PWSH'];
  if (fromEnv != null && fromEnv.isNotEmpty && File(fromEnv).existsSync()) {
    return fromEnv;
  }
  final which = Process.runSync('sh', <String>['-c', 'command -v pwsh']);
  if (which.exitCode == 0) {
    final path = which.stdout.toString().trim();
    if (path.isNotEmpty && File(path).existsSync()) return path;
  }
  return null;
}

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

Set<String> _namesIn(Directory directory) => directory
    .listSync()
    .map((entity) => entity.uri.pathSegments.where((s) => s.isNotEmpty).last)
    .toSet();

Future<void> _waitForFile(
  File file, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await file.exists()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> _writeBytesWithRetry(File file, List<int> bytes) async {
  Object? lastError;
  for (var attempt = 0; attempt < 80; attempt++) {
    try {
      await file.writeAsBytes(bytes, flush: true);
      return;
    } catch (error) {
      lastError = error;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  Error.throwWithStackTrace(lastError!, StackTrace.current);
}

Future<void> _writeMarkerApp(
  Directory appDir,
  Directory scratch,
  String markerName,
) async {
  if (!Platform.isWindows) return;
  final csc = _findCsc();
  if (csc == null) {
    throw StateError('csc.exe was not found to build the marker executable');
  }
  final sep = Platform.pathSeparator;
  final source = File('${scratch.path}${sep}legacy_marker.cs')
    ..writeAsStringSync(
      'using System.IO;\n'
      'class Program {\n'
      '  static void Main() {\n'
      '    File.WriteAllText(Path.Combine(\n'
      '      System.Environment.CurrentDirectory, "$markerName"), "started");\n'
      '  }\n'
      '}\n',
    );
  final compiled = File('${scratch.path}${sep}legacy_marker.exe');
  final build = await Process.run(csc, <String>[
    '/nologo',
    '/target:exe',
    '/out:${compiled.path}',
    source.path,
  ]);
  expect(
    build.exitCode,
    0,
    reason: 'csc failed: ${build.stdout} ${build.stderr}',
  );
  await compiled.copy(
    '${appDir.path}$sep${current.bundleExecutableName}',
  );
}

void _writePosixLauncherShim(File launcher) {
  launcher.writeAsStringSync(
    '#!/bin/sh\n'
    'root="\$(cd "\$(dirname "\$0")" && pwd)"\n'
    'if [ -s "\$root/app/StudyReviewTracker.exe" ] && '
    '[ -s "\$root/app/flutter_windows.dll" ] && '
    '[ -s "\$root/app/data/app.so" ] && '
    '[ -s "\$root/app/data/icudtl.dat" ]; then\n'
    '  printf started > "\$root/app/launched.marker"\n'
    'fi\n'
    'exit 0\n',
  );
  final chmod = Process.runSync('chmod', <String>['+x', launcher.path]);
  expect(chmod.exitCode, 0);
}

Future<int> _exitedProcessId(String powerShell) async {
  final child = await Process.start(powerShell, <String>[
    '-NoProfile',
    '-Command',
    'Start-Sleep -Milliseconds 150',
  ]);
  await child.exitCode;
  return child.pid;
}

List<String> _helperArguments(File script) => Platform.isWindows
    ? <String>[
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
      ]
    : <String>[
        '-NoProfile',
        '-NonInteractive',
        '-File',
        script.path,
      ];

const List<String> _requiredEntries = <String>[
  'StudyReviewTracker.exe',
  'flutter_windows.dll',
  'data/app.so',
  'data/icudtl.dat',
];

void main() {
  final powerShell = _findPowerShell();
  final noPowerShell = powerShell == null
      ? 'PowerShell is not available on this machine'
      : false;

  test(
    'v1.5.38 flat install upgrades with the legacy updater to the published launcher layout',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final pwsh = powerShell!;
      final sep = Platform.pathSeparator;
      final root = await Directory.systemTemp.createTemp('srt_legacy_1538');
      addTearDown(() async {
        try {
          if (await root.exists()) await root.delete(recursive: true);
        } catch (_) {
          // A still-running started app may hold the folder briefly.
        }
      });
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
      final oldZip = downloads[0];
      final newZip = downloads[1];

      // The old release has the flat layout 1.5.38 installed: the real exe,
      // DLLs and data/ sit directly in the install root.
      final oldEntries = _fileEntries(oldZip);
      expect(
        oldEntries.keys,
        containsAll(_requiredEntries),
      );
      expect(oldEntries.keys.where((name) => name.startsWith('app/')), isEmpty);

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
      File('${install.path}${sep}old_plugin.dll').writeAsBytesSync(_pe());
      expect(
        _treeDigests(install)['old_plugin.dll'],
        _sha(_pe()),
      );

      // The latest published asset must be the new launcher layout.
      final newEntries = _fileEntries(newZip);
      final rootEntries = <String, List<int>>{};
      final appEntries = <String, List<int>>{};
      for (final entry in newEntries.entries) {
        if (entry.key.startsWith('app/')) {
          appEntries[entry.key.substring(4)] = entry.value;
        } else {
          rootEntries[entry.key] = entry.value;
        }
      }
      expect(
        rootEntries.keys,
        containsAll(_requiredEntries),
      );
      expect(appEntries.keys, containsAll(_requiredEntries));
      expect(
        current.looksLikePeImage(rootEntries['StudyReviewTracker.exe']!),
        isTrue,
      );
      expect(
        current.looksLikePeImage(rootEntries['flutter_windows.dll']!),
        isTrue,
      );

      // Stage the real published archive with the real v1.5.38 applier.
      String? scriptPath;
      final legacyApplier = legacy.ZipUpdateApplier(
        startHelper: (executable, args, cwd) async {
          scriptPath = args[args.indexOf('-File') + 1];
        },
      );
      final staged = await legacyApplier.applyAfterExit(
        newZip,
        install,
        processId: await _exitedProcessId(pwsh),
      );
      expect(staged.deferred, isTrue);
      expect(staged.appliedFiles, newEntries.length);
      expect(scriptPath, isNotNull);
      final script = File(scriptPath!);
      expect(script.existsSync(), isTrue);
      final stagingDirs = parent
          .listSync()
          .whereType<Directory>()
          .where(
            (dir) => dir.uri.pathSegments
                .where((s) => s.isNotEmpty)
                .last
                .startsWith('.$installName.staging-'),
          )
          .toList();
      expect(stagingDirs, hasLength(1));
      final staging = stagingDirs.single;
      expect(
        _treeDigests(install),
        <String, String>{
          ..._digests(oldEntries),
          'old_plugin.dll': _sha(_pe()),
        },
        reason: 'the legacy staging step must not touch the old install',
      );
      expect(
        File('${staging.path}${sep}flutter_windows.dll').readAsBytesSync(),
        rootEntries['flutter_windows.dll'],
        reason: 'the root compatibility stub must be staged as shipped',
      );
      expect(
        File(
          '${staging.path}${sep}app${sep}flutter_windows.dll',
        ).readAsBytesSync(),
        appEntries['flutter_windows.dll'],
      );

      // The old helper starts the root StudyReviewTracker.exe after the swap.
      // Windows runs the real published launcher and a marker app; POSIX
      // cannot execute a PE launcher, so a documented shell shim stands in for
      // the start step only.
      final markerName = 'launched.marker';
      if (Platform.isWindows) {
        await _writeMarkerApp(
          Directory('${staging.path}${sep}app'),
          root,
          markerName,
        );
      } else {
        _writePosixLauncherShim(
          File('${staging.path}$sep${current.bundleExecutableName}'),
        );
      }
      final helper = await Process.run(
        pwsh,
        _helperArguments(script),
        workingDirectory: parent.path,
      ).timeout(const Duration(seconds: 60));
      expect(
        helper.exitCode,
        0,
        reason: 'stdout: ${helper.stdout}\nstderr: ${helper.stderr}',
      );

      final appDir = Directory('${install.path}${sep}app');
      final marker = File('${appDir.path}$sep$markerName');
      await _waitForFile(marker);
      expect(
        await marker.exists(),
        isTrue,
        reason: 'the upgraded root launcher must start the app folder',
      );
      expect(await marker.readAsString(), 'started');

      // Put the real published files back after the marker/shim execution so
      // the final upgraded installation is byte-identical to the release.
      if (!Platform.isWindows) {
        await _writeBytesWithRetry(
          File('${install.path}$sep${current.bundleExecutableName}'),
          rootEntries['StudyReviewTracker.exe']!,
        );
      } else {
        await _writeBytesWithRetry(
          File('${appDir.path}$sep${current.bundleExecutableName}'),
          appEntries['StudyReviewTracker.exe']!,
        );
      }
      await marker.delete();

      expect(_namesIn(parent), <String>{installName});
      expect(_namesIn(install), <String>{
        'StudyReviewTracker.exe',
        'flutter_windows.dll',
        'data',
        'app',
      });
      expect(
        _namesIn(install).where(
          (name) => name.startsWith('.app.') || name == 'old_plugin.dll',
        ),
        isEmpty,
      );
      expect(
        _treeDigests(appDir),
        _digests(appEntries),
        reason: 'the upgraded app folder must match the published bundle',
      );
      expect(
        File('${install.path}${sep}StudyReviewTracker.exe').readAsBytesSync(),
        rootEntries['StudyReviewTracker.exe'],
        reason: 'the root launcher must be the published stable launcher',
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

      // The current startup recovery sees the upgraded app folder as healthy
      // and leaves the launcher and app untouched.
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
      expect(_treeDigests(appDir), _digests(appEntries));
    },
    skip: noPowerShell,
  );
}
