import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/updates/services/update_applier.dart';

/// Finds a PowerShell to run the generated Windows helper script with.
/// Windows CI always has `powershell.exe`; on POSIX the tests run when `pwsh`
/// is installed (set `PWSH` or put `pwsh` on PATH), otherwise they are skipped.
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

List<int> _pe([int length = 256]) {
  final bytes = Uint8List(length < 256 ? 256 : length);
  bytes[0] = 0x4D;
  bytes[1] = 0x5A;
  ByteData.sublistView(bytes).setUint32(0x3C, 0x80, Endian.little);
  bytes[0x80] = 0x50;
  bytes[0x81] = 0x45;
  return bytes;
}

Set<String> _namesIn(Directory directory) => directory
    .listSync()
    .map((entity) => entity.uri.pathSegments.where((s) => s.isNotEmpty).last)
    .toSet();

Future<void> _waitForFile(
  File file, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await file.exists()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

String? _findCsc() {
  final systemRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final candidates = <String>[
    '$systemRoot\\Microsoft.NET\\Framework64\\v4.0.30319\\csc.exe',
    '$systemRoot\\Microsoft.NET\\Framework\\v4.0.30319\\csc.exe',
  ];
  for (final candidate in candidates) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

String? _findDotnet() {
  final fromEnv = Platform.environment['DOTNET'];
  if (fromEnv != null && fromEnv.isNotEmpty && File(fromEnv).existsSync()) {
    return fromEnv;
  }
  if (Platform.isWindows) return null;
  final which = Process.runSync('sh', <String>['-c', 'command -v dotnet']);
  if (which.exitCode == 0) {
    final path = which.stdout.toString().trim();
    if (path.isNotEmpty && File(path).existsSync()) return path;
  }
  return null;
}

class _LauncherRunner {
  const _LauncherRunner(
    this.layoutRoot,
    this.executable,
    this.prefixArgs,
    this.files,
  );

  final Directory layoutRoot;
  final String executable;
  final List<String> prefixArgs;
  final List<String> files;

  Future<ProcessResult> run({List<String> args = const <String>[]}) =>
      Process.run(
        executable,
        <String>[...prefixArgs, ...args],
        workingDirectory: layoutRoot.path,
        environment: const <String, String>{'SRT_LAUNCHER_NO_DIALOG': '1'},
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 30));
}

/// Compiles the real `tool/windows_launcher.cs` into [layoutRoot]. Windows uses
/// the .NET Framework `csc.exe`, like the Windows launcher tests; other
/// systems build the same source with `dotnet` when it is installed, so the
/// compiled launcher's behaviour is also tested on Linux. Tests are skipped
/// only when neither compiler is available.
Future<_LauncherRunner> _compileLauncher(
  Directory layoutRoot,
  Directory scratch,
) async {
  final sep = Platform.pathSeparator;
  final source = File('${scratch.path}${sep}windows_launcher.cs')
    ..writeAsStringSync(File('tool/windows_launcher.cs').readAsStringSync());
  if (Platform.isWindows) {
    final csc = _findCsc();
    if (csc == null) {
      throw StateError('csc.exe was not found to build the launcher');
    }
    final launcher = File('${layoutRoot.path}$sep$bundleExecutableName');
    final built = await Process.run(csc, <String>[
      '/nologo',
      '/target:winexe',
      '/optimize+',
      '/out:${launcher.path}',
      source.path,
    ]);
    expect(
      built.exitCode,
      0,
      reason: 'csc failed: ${built.stdout} ${built.stderr}',
    );
    return _LauncherRunner(
      layoutRoot,
      launcher.path,
      const <String>[],
      const <String>[bundleExecutableName],
    );
  }
  final dotnet = _findDotnet();
  if (dotnet == null) {
    throw StateError('dotnet was not found to build the launcher');
  }
  final version = await Process.run(dotnet, <String>['--version']);
  expect(
    version.exitCode,
    0,
    reason: 'dotnet --version failed: ${version.stdout} ${version.stderr}',
  );
  final major = version.stdout.toString().trim().split('.').first;
  final buildDir = Directory('${scratch.path}${sep}launcher_build')
    ..createSync(recursive: true);
  File('${buildDir.path}${sep}windows_launcher.cs')
      .writeAsStringSync(source.readAsStringSync());
  final project = File('${buildDir.path}${sep}launcher.csproj')
    ..writeAsStringSync(
      '<Project Sdk="Microsoft.NET.Sdk">\n'
      '  <PropertyGroup>\n'
      '    <OutputType>Exe</OutputType>\n'
      '    <TargetFramework>net$major.0</TargetFramework>\n'
      '    <AssemblyName>launcher</AssemblyName>\n'
      '    <Nullable>disable</Nullable>\n'
      '    <ImplicitUsings>disable</ImplicitUsings>\n'
      '    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>\n'
      '    <NuGetAudit>false</NuGetAudit>\n'
      '    <RestoreIgnoreFailedSources>true</RestoreIgnoreFailedSources>\n'
      '  </PropertyGroup>\n'
      '  <ItemGroup>\n'
      '    <Compile Include="windows_launcher.cs" />\n'
      '  </ItemGroup>\n'
      '</Project>\n',
    );
  final outDir = Directory('${buildDir.path}${sep}out');
  final built = await Process.run(
    dotnet,
    <String>[
      'build',
      project.path,
      '-c',
      'Release',
      '-o',
      outDir.path,
      '--nologo',
      '-v',
      'q',
    ],
    environment: const <String, String>{
      'DOTNET_CLI_TELEMETRY_OPTOUT': '1',
      'DOTNET_NOLOGO': '1',
      'DOTNET_SKIP_FIRST_TIME_EXPERIENCE': '1',
    },
  );
  expect(
    built.exitCode,
    0,
    reason: 'dotnet build failed: ${built.stdout} ${built.stderr}',
  );
  const files = <String>[
    'launcher.dll',
    'launcher.runtimeconfig.json',
    'launcher.deps.json',
  ];
  for (final name in files) {
    await File('${outDir.path}$sep$name').copy('${layoutRoot.path}$sep$name');
  }
  return _LauncherRunner(
    layoutRoot,
    dotnet,
    <String>['${layoutRoot.path}${sep}launcher.dll'],
    files,
  );
}

/// Writes a runnable `StudyReviewTracker.exe` that drops [markerName] in its
/// working directory. On Windows a tiny C# program is compiled with the .NET
/// Framework `csc.exe`; elsewhere a shell script stands in for the Windows
/// executable because a PE image cannot run on Linux.
Future<void> _writeRunnable(
  Directory install,
  String markerName,
  Directory scratch,
) async {
  final exe =
      File('${install.path}${Platform.pathSeparator}$bundleExecutableName');
  if (Platform.isWindows) {
    final csc = _findCsc();
    if (csc == null) {
      throw StateError('csc.exe was not found to build the marker executable');
    }
    final source = File(
      '${scratch.path}${Platform.pathSeparator}marker_$markerName.cs',
    )..writeAsStringSync(
        'using System.IO;\n'
        'class Program {\n'
        '  static void Main() {\n'
        '    File.WriteAllText(Path.Combine('
        'System.Environment.CurrentDirectory, "$markerName"), "started");\n'
        '  }\n'
        '}\n',
      );
    final compiled = File(
      '${scratch.path}${Platform.pathSeparator}marker_$markerName.exe',
    );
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
    await compiled.copy(exe.path);
    source.deleteSync();
    if (await compiled.exists()) compiled.deleteSync();
  } else {
    exe.writeAsStringSync(
      '#!/bin/sh\nprintf started > "\$(dirname "\$0")/$markerName"\n',
    );
    final chmod = await Process.run('chmod', <String>['+x', exe.path]);
    expect(chmod.exitCode, 0);
  }
}

Future<void> _writeOldInstall(Directory install) async {
  await install.create(recursive: true);
  File('${install.path}/$bundleExecutableName').writeAsBytesSync(_pe(512));
  File('${install.path}/flutter_windows.dll').writeAsBytesSync(_pe(512));
  File('${install.path}/old_plugin.dll').writeAsBytesSync(_pe());
  File('${install.path}/data/app.so')
    ..createSync(recursive: true)
    ..writeAsStringSync('StudyReviewTracker/1.5.31+51');
  File('${install.path}/data/icudtl.dat').writeAsBytesSync(
    List<int>.filled(64, 1),
  );
  File('${install.path}/data/flutter_assets/old_asset.txt')
    ..createSync(recursive: true)
    ..writeAsStringSync('old asset');
}

Future<void> _writeNewStaging(
  Directory staging, {
  required Directory scratch,
  bool runnable = true,
}) async {
  await staging.create(recursive: true);
  if (runnable) {
    await _writeRunnable(staging, 'launched.marker', scratch);
  } else {
    File('${staging.path}/$bundleExecutableName')
        .writeAsStringSync('not a runnable executable');
  }
  File('${staging.path}/flutter_windows.dll').writeAsBytesSync(_pe(1024));
  File('${staging.path}/data/app.so')
    ..createSync(recursive: true)
    ..writeAsStringSync('StudyReviewTracker/1.5.40+60');
  File('${staging.path}/data/icudtl.dat').writeAsBytesSync(
    List<int>.filled(64, 2),
  );
  File('${staging.path}/data/flutter_assets/new_asset.txt')
    ..createSync(recursive: true)
    ..writeAsStringSync('new asset');
}

File _writeHelper(
  Directory parent, {
  required Directory install,
  required Directory staging,
  required Directory backup,
  required int processId,
  int swapAttempts = 20,
}) {
  final script = File(
    '${parent.path}${Platform.pathSeparator}'
    '.${install.uri.pathSegments.where((s) => s.isNotEmpty).last}'
    '.apply-test.ps1',
  );
  final text = buildWindowsApplyScript(
    installPath: install.path,
    stagingPath: staging.path,
    backupPath: backup.path,
    scriptPath: script.path,
    processId: processId,
    swapAttempts: swapAttempts,
    swapDelayMilliseconds: 150,
  );
  script.writeAsStringSync('\uFEFF$text');
  return script;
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

Future<ProcessResult> _runHelper(
  String powerShell,
  File script,
  Directory parent,
) =>
    Process.run(
      powerShell,
      _helperArguments(script),
      workingDirectory: parent.path,
    ).timeout(const Duration(seconds: 45));

void main() {
  final powerShell = _findPowerShell();
  final noPowerShell = powerShell == null
      ? 'PowerShell is not available on this machine'
      : false;
  final hasLauncherCompiler =
      Platform.isWindows ? _findCsc() != null : _findDotnet() != null;
  final noLauncherCompiler = hasLauncherCompiler
      ? false
      : 'The C# launcher needs csc.exe on Windows or dotnet on other systems';

  group('PowerShell apply helper', () {
    late Directory root;
    late Directory parent;
    late Directory install;
    late Directory staging;
    late Directory backup;
    late String installName;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('srt_helper_e2e');
      final sep = Platform.pathSeparator;
      parent = Directory(
        <String>[
          root.path,
          'Ali Reza',
          'برنامه‌ها',
          "Helper Test [1405]'s",
        ].join(sep),
      )..createSync(recursive: true);
      installName = "Study Review Tracker's [1405]";
      install = Directory('${parent.path}$sep$installName');
      staging = Directory('${parent.path}$sep.$installName.staging-1');
      backup = Directory('${parent.path}$sep.$installName.backup-1');
      await _writeOldInstall(install);
      await _writeNewStaging(staging, scratch: root);
    });

    tearDown(() async {
      try {
        if (await root.exists()) await root.delete(recursive: true);
      } catch (_) {
        // A still-running started app holds the folder briefly on Windows.
      }
    });

    test(
      'swaps a staged bundle, starts the new build and cleans up',
      () async {
        final script = _writeHelper(
          parent,
          install: install,
          staging: staging,
          backup: backup,
          processId: await _exitedProcessId(powerShell!),
        );
        final result = await _runHelper(powerShell, script, parent);
        expect(
          result.exitCode,
          0,
          reason: 'stdout: ${result.stdout}\nstderr: ${result.stderr}',
        );

        final marker = File('${install.path}/launched.marker');
        await _waitForFile(marker);
        expect(
          await marker.exists(),
          isTrue,
          reason: 'the new build must have started from the swapped folder',
        );
        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.40+60',
        );
        expect(
          File('${install.path}/data/flutter_assets/new_asset.txt')
              .readAsStringSync(),
          'new asset',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isFalse);
        expect(
          File('${install.path}/data/flutter_assets/old_asset.txt')
              .existsSync(),
          isFalse,
        );
        expect(_namesIn(parent), <String>{installName});
        expect(await staging.exists(), isFalse);
        expect(await backup.exists(), isFalse);
        expect(await script.exists(), isFalse);
      },
      skip: noPowerShell,
    );

    test(
      'an incomplete staging folder leaves the old app and no leftovers',
      () async {
        File('${staging.path}/data/app.so').deleteSync();
        final script = _writeHelper(
          parent,
          install: install,
          staging: staging,
          backup: backup,
          processId: await _exitedProcessId(powerShell!),
        );
        final result = await _runHelper(powerShell, script, parent);
        expect(result.exitCode, isNot(0));

        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.31+51',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
        expect(
          File('${install.path}/data/flutter_assets/old_asset.txt')
              .readAsStringSync(),
          'old asset',
        );
        expect(
          File('${install.path}/data/flutter_assets/new_asset.txt')
              .existsSync(),
          isFalse,
        );
        expect(File('${install.path}/launched.marker').existsSync(), isFalse);
        expect(_namesIn(parent), <String>{installName});
        expect(await staging.exists(), isFalse);
        expect(await backup.exists(), isFalse);
        expect(await script.exists(), isFalse);
      },
      skip: noPowerShell,
    );

    test(
      'a new build that cannot start is rolled back and the old app runs',
      () async {
        await staging.delete(recursive: true);
        await _writeNewStaging(staging, scratch: root, runnable: false);
        final script = _writeHelper(
          parent,
          install: install,
          staging: staging,
          backup: backup,
          processId: await _exitedProcessId(powerShell!),
        );
        final result = await _runHelper(powerShell, script, parent);
        expect(result.exitCode, isNot(0));

        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.31+51',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
        expect(
          File('${install.path}/data/flutter_assets/old_asset.txt')
              .readAsStringSync(),
          'old asset',
        );
        expect(
          File('${install.path}/data/flutter_assets/new_asset.txt')
              .existsSync(),
          isFalse,
        );
        expect(File('${install.path}/launched.marker').existsSync(), isFalse);
        expect(_namesIn(parent), <String>{installName});
        expect(await staging.exists(), isFalse);
        expect(await backup.exists(), isFalse);
        expect(await script.exists(), isFalse);
      },
      skip: noPowerShell,
    );

    test(
      'retries folder moves while another process locks a file',
      () async {
        final lockedFile = File(
          '${install.path}${Platform.pathSeparator}data${Platform.pathSeparator}app.so',
        );
        final flag = File('${root.path}${Platform.pathSeparator}lock_ready');
        final locker = await Process.start(
          powerShell!,
          <String>[
            '-NoProfile',
            '-Command',
            r'$f=[System.IO.File]::Open($env:LOCKPATH,'
                r'[System.IO.FileMode]::Open,[System.IO.FileAccess]::Read,'
                r'[System.IO.FileShare]::Read); '
                r'[System.IO.File]::WriteAllText($env:LOCKFLAG,"locked"); '
                r'Start-Sleep -Milliseconds 1800; $f.Close()',
          ],
          environment: <String, String>{
            'LOCKPATH': lockedFile.path,
            'LOCKFLAG': flag.path,
          },
        );
        addTearDown(() async {
          locker.kill();
          await locker.exitCode;
        });
        await _waitForFile(flag, timeout: const Duration(seconds: 10));
        expect(await flag.exists(), isTrue, reason: 'the locker never started');

        final script = _writeHelper(
          parent,
          install: install,
          staging: staging,
          backup: backup,
          processId: await _exitedProcessId(powerShell),
          swapAttempts: 30,
        );
        final result = await _runHelper(powerShell, script, parent);
        expect(
          result.exitCode,
          0,
          reason: 'stdout: ${result.stdout}\nstderr: ${result.stderr}',
        );
        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.40+60',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isFalse);
        final marker = File('${install.path}/launched.marker');
        await _waitForFile(marker);
        expect(await marker.exists(), isTrue);
        expect(_namesIn(parent), <String>{installName});
        expect(await script.exists(), isFalse);
      },
      skip: !Platform.isWindows
          ? 'File locks block folder moves only on Windows'
          : noPowerShell,
    );

    test(
      'a real helper killed before the swap is cleaned up at startup',
      () async {
        final sleeper = await Process.start(powerShell!, <String>[
          '-NoProfile',
          '-Command',
          'Start-Sleep -Seconds 30',
        ]);
        final script = _writeHelper(
          parent,
          install: install,
          staging: staging,
          backup: backup,
          processId: sleeper.pid,
        );
        final helper = await Process.start(
          powerShell,
          _helperArguments(script),
          workingDirectory: parent.path,
        );
        addTearDown(() async {
          try {
            helper.kill();
          } catch (_) {}
          await helper.exitCode;
          try {
            sleeper.kill();
          } catch (_) {}
          await sleeper.exitCode;
        });

        // The helper waits for the sleeping app process, so it has not
        // touched the folders yet when it is killed.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(await backup.exists(), isFalse);
        expect(await script.exists(), isTrue);
        helper.kill();
        await helper.exitCode;

        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.31+51',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
        expect(await staging.exists(), isTrue);
        expect(await script.exists(), isTrue);

        final result =
            await const ZipUpdateApplier().recoverInterruptedApply(install);
        expect(result.restoredFrom, UpdateRecoverySource.none);
        expect(result.removedLeftovers, 2);
        expect(result.recovered, isFalse);
        expect(result.foundLeftovers, isTrue);
        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.31+51',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
        expect(
          File('${install.path}/data/flutter_assets/old_asset.txt')
              .readAsStringSync(),
          'old asset',
        );
        expect(
          File('${install.path}/data/flutter_assets/new_asset.txt')
              .existsSync(),
          isFalse,
        );
        expect(_namesIn(parent), <String>{installName});
        expect(await staging.exists(), isFalse);
        expect(await backup.exists(), isFalse);
        expect(await script.exists(), isFalse);
      },
      skip: noPowerShell,
    );

    test(
      'startup recovery restores the old app after a crash between the moves',
      () async {
        final script = _writeHelper(
          parent,
          install: install,
          staging: staging,
          backup: backup,
          processId: await _exitedProcessId(powerShell!),
        );
        // A real PowerShell performs the first folder move, like a helper
        // that is killed right after moving the old folder aside.
        final moved = await Process.run(
          powerShell,
          <String>[
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            r'[System.IO.Directory]::Move($env:SRC,$env:DST)',
          ],
          environment: <String, String>{
            'SRC': install.path,
            'DST': backup.path,
          },
        );
        expect(
          moved.exitCode,
          0,
          reason: 'stdout: ${moved.stdout}\nstderr: ${moved.stderr}',
        );
        expect(await install.exists(), isFalse);
        expect(await backup.exists(), isTrue);
        expect(await staging.exists(), isTrue);
        expect(await script.exists(), isTrue);

        final result =
            await const ZipUpdateApplier().recoverInterruptedApply(install);
        expect(result.restoredFrom, UpdateRecoverySource.backup);
        expect(result.removedLeftovers, 2);
        expect(result.recovered, isTrue);
        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.31+51',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
        expect(
          File('${install.path}/data/flutter_assets/old_asset.txt')
              .readAsStringSync(),
          'old asset',
        );
        expect(
          File('${install.path}/data/flutter_assets/new_asset.txt')
              .existsSync(),
          isFalse,
        );
        expect(File('${install.path}/launched.marker').existsSync(), isFalse);
        expect(_namesIn(parent), <String>{installName});
        expect(await staging.exists(), isFalse);
        expect(await backup.exists(), isFalse);
        expect(await script.exists(), isFalse);
      },
      skip: noPowerShell,
    );

    test(
      'startup recovery keeps a complete new install and removes the backup',
      () async {
        Future<void> move(String from, String to) async {
          final moved = await Process.run(
            powerShell!,
            <String>[
              '-NoProfile',
              '-NonInteractive',
              '-Command',
              r'[System.IO.Directory]::Move($env:SRC,$env:DST)',
            ],
            environment: <String, String>{'SRC': from, 'DST': to},
          );
          expect(
            moved.exitCode,
            0,
            reason: 'stdout: ${moved.stdout}\nstderr: ${moved.stderr}',
          );
        }

        // Both swap moves succeeded and only cleanup was interrupted.
        await move(install.path, backup.path);
        await move(staging.path, install.path);
        // On POSIX the test staging uses a shell shim for the exe; give the
        // recovered new install a real PE header like the published bundle.
        File('${install.path}/$bundleExecutableName')
            .writeAsBytesSync(_pe(512));
        final staleStaging = Directory(
          '${parent.path}${Platform.pathSeparator}.$installName.staging-stale',
        )..createSync();
        final script = _writeHelper(
          parent,
          install: install,
          staging: staging,
          backup: backup,
          processId: await _exitedProcessId(powerShell!),
        );

        final result =
            await const ZipUpdateApplier().recoverInterruptedApply(install);
        expect(result.restoredFrom, UpdateRecoverySource.none);
        expect(result.removedLeftovers, 3);
        expect(result.recovered, isFalse);
        expect(result.foundLeftovers, isTrue);
        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.40+60',
        );
        expect(
          File('${install.path}/data/flutter_assets/new_asset.txt')
              .readAsStringSync(),
          'new asset',
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isFalse);
        expect(
          File('${install.path}/data/flutter_assets/old_asset.txt')
              .existsSync(),
          isFalse,
        );
        expect(_namesIn(parent), <String>{installName});
        expect(await backup.exists(), isFalse);
        expect(await staging.exists(), isFalse);
        expect(await staleStaging.exists(), isFalse);
        expect(await script.exists(), isFalse);
      },
      skip: noPowerShell,
    );

    test(
      'helper swaps only the app folder and leaves the launcher in place',
      () async {
        final layoutRoot = Directory('${root.path}/launcher-layout')
          ..createSync();
        final launcher = File(
          '${layoutRoot.path}${Platform.pathSeparator}$bundleExecutableName',
        )..writeAsBytesSync(_pe(640));
        File('${layoutRoot.path}${Platform.pathSeparator}flutter_windows.dll')
            .writeAsBytesSync(_pe(256));
        final app = Directory('${layoutRoot.path}${Platform.pathSeparator}app');
        final appStaging = Directory(
          '${layoutRoot.path}${Platform.pathSeparator}.app.staging-1',
        );
        final appBackup = Directory(
          '${layoutRoot.path}${Platform.pathSeparator}.app.backup-1',
        );
        await _writeOldInstall(app);
        await _writeNewStaging(appStaging, scratch: root);
        final script = _writeHelper(
          layoutRoot,
          install: app,
          staging: appStaging,
          backup: appBackup,
          processId: await _exitedProcessId(powerShell!),
        );

        final result = await _runHelper(powerShell, script, layoutRoot);
        expect(
          result.exitCode,
          0,
          reason: 'stdout: ${result.stdout}\nstderr: ${result.stderr}',
        );

        final marker = File(
          '${app.path}${Platform.pathSeparator}launched.marker',
        );
        await _waitForFile(marker);
        expect(await marker.exists(), isTrue);
        expect(
          File('${app.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.40+60',
        );
        expect(
          File('${app.path}/data/flutter_assets/new_asset.txt')
              .readAsStringSync(),
          'new asset',
        );
        expect(File('${app.path}/old_plugin.dll').existsSync(), isFalse);
        expect(
          launcher.readAsBytesSync(),
          _pe(640),
          reason: 'the stable launcher must stay byte-identical',
        );
        expect(
          File('${layoutRoot.path}${Platform.pathSeparator}flutter_windows.dll')
              .readAsBytesSync(),
          _pe(256),
        );
        expect(
          _namesIn(layoutRoot),
          <String>{bundleExecutableName, 'flutter_windows.dll', 'app'},
          reason: 'no staging, backup or script may remain in the root',
        );
      },
      skip: noPowerShell,
    );

    test(
      'startup recovery restores the app folder beside an intact launcher',
      () async {
        final layoutRoot = Directory('${root.path}/launcher-layout')
          ..createSync();
        final sep = Platform.pathSeparator;
        final launcher = File('${layoutRoot.path}$sep$bundleExecutableName')
          ..writeAsBytesSync(_pe(640));
        final app = Directory('${layoutRoot.path}${sep}app');
        final appStaging = Directory(
          '${layoutRoot.path}$sep.app.staging-1',
        );
        final appBackup = Directory(
          '${layoutRoot.path}$sep.app.backup-1',
        );
        await _writeOldInstall(app);
        await _writeNewStaging(appStaging, scratch: root);
        final script = _writeHelper(
          layoutRoot,
          install: app,
          staging: appStaging,
          backup: appBackup,
          processId: await _exitedProcessId(powerShell!),
        );
        // A real PowerShell performs the first move, like a helper killed
        // right after moving the old app folder aside.
        final moved = await Process.run(
          powerShell,
          <String>[
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            r'[System.IO.Directory]::Move($env:SRC,$env:DST)',
          ],
          environment: <String, String>{
            'SRC': app.path,
            'DST': appBackup.path,
          },
        );
        expect(
          moved.exitCode,
          0,
          reason: 'stdout: ${moved.stdout}\nstderr: ${moved.stderr}',
        );
        expect(await app.exists(), isFalse);
        expect(await appBackup.exists(), isTrue);
        expect(await appStaging.exists(), isTrue);
        expect(await launcher.exists(), isTrue);

        final result =
            await const ZipUpdateApplier().recoverInterruptedApply(app);
        expect(result.restoredFrom, UpdateRecoverySource.backup);
        expect(result.removedLeftovers, 2);
        expect(
          File('${app.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.31+51',
        );
        expect(File('${app.path}/old_plugin.dll').existsSync(), isTrue);
        expect(File('${app.path}/launched.marker').existsSync(), isFalse);
        expect(launcher.readAsBytesSync(), _pe(640));
        expect(
          _namesIn(layoutRoot),
          <String>{bundleExecutableName, 'app'},
        );
        expect(await appBackup.exists(), isFalse);
        expect(await appStaging.exists(), isFalse);
        expect(await script.exists(), isFalse);
      },
      skip: noPowerShell,
    );

    test(
      'C# launcher restores a complete backup and starts the app',
      () async {
        final layoutRoot = Directory('${root.path}/launcher-exe')..createSync();
        final sep = Platform.pathSeparator;
        final runner = await _compileLauncher(layoutRoot, root);
        final launcherBefore = <String, List<int>>{
          for (final name in runner.files)
            name: File('${layoutRoot.path}$sep$name').readAsBytesSync(),
        };
        final backup = Directory('${layoutRoot.path}$sep.app.backup-2')
          ..createSync();
        await _writeNewStaging(backup, scratch: root);
        final staging = Directory('${layoutRoot.path}$sep.app.staging-1')
          ..createSync();
        await _writeNewStaging(staging, scratch: root);
        File('${staging.path}/data/app.so')
            .writeAsStringSync('StudyReviewTracker/9.9.9+99');
        final app = Directory('${layoutRoot.path}${sep}app');
        expect(app.existsSync(), isFalse);

        final run = await runner.run();
        expect(
          run.exitCode,
          0,
          reason: 'launcher stdout: ${run.stdout}\n${run.stderr}',
        );
        final marker = File('${app.path}${sep}launched.marker');
        await _waitForFile(marker);
        expect(await marker.exists(), isTrue);
        expect(
          File('${app.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.40+60',
          reason: 'the launcher must prefer the complete backup',
        );
        for (final entry in launcherBefore.entries) {
          expect(
            File('${layoutRoot.path}$sep${entry.key}').readAsBytesSync(),
            entry.value,
            reason: '${entry.key} must stay in place',
          );
        }
      },
      skip: noLauncherCompiler,
    );

    test(
      'C# launcher promotes a complete staging folder when no backup exists',
      () async {
        final layoutRoot = Directory('${root.path}/launcher-exe')..createSync();
        final sep = Platform.pathSeparator;
        final runner = await _compileLauncher(layoutRoot, root);
        final staging = Directory('${layoutRoot.path}$sep.app.staging-5')
          ..createSync();
        await _writeNewStaging(staging, scratch: root);

        final run = await runner.run();
        expect(
          run.exitCode,
          0,
          reason: 'launcher stdout: ${run.stdout}\n${run.stderr}',
        );
        final app = Directory('${layoutRoot.path}${sep}app');
        final marker = File('${app.path}${sep}launched.marker');
        await _waitForFile(marker);
        expect(await marker.exists(), isTrue);
        expect(
          File('${app.path}/data/app.so').readAsStringSync(),
          'StudyReviewTracker/1.5.40+60',
        );
        expect(staging.existsSync(), isFalse);
      },
      skip: noLauncherCompiler,
    );

    test(
      'C# launcher shows a clear error and removes broken state when no copy is healthy',
      () async {
        final layoutRoot = Directory('${root.path}/launcher-broken')
          ..createSync();
        final sep = Platform.pathSeparator;
        final runner = await _compileLauncher(layoutRoot, root);
        final launcherFiles = runner.files.toSet();
        final app = Directory('${layoutRoot.path}${sep}app')..createSync();
        File('${app.path}${sep}StudyReviewTracker.exe')
          ..createSync(recursive: true)
          ..writeAsStringSync('broken executable');
        final backup = Directory('${layoutRoot.path}$sep.app.backup-1')
          ..createSync();
        File('${backup.path}${sep}partial.bin').writeAsStringSync('x');
        final staging = Directory('${layoutRoot.path}$sep.app.staging-2')
          ..createSync();
        File('${staging.path}${sep}partial.bin').writeAsStringSync('x');
        final script = File('${layoutRoot.path}$sep.app.apply-1.ps1')
          ..writeAsStringSync('# stale');

        final run = await runner.run();
        expect(run.exitCode, isNot(0));
        final output = '${run.stdout}\n${run.stderr}';
        expect(output, contains('پوشهٔ سالم برنامه پیدا نشد'));
        expect(output, contains('دوباره نصب کن'));
        expect(await app.exists(), isFalse);
        expect(await backup.exists(), isFalse);
        expect(await staging.exists(), isFalse);
        expect(await script.exists(), isFalse);
        expect(
          File('${layoutRoot.path}${sep}launched.marker').existsSync(),
          isFalse,
        );
        expect(_namesIn(layoutRoot), launcherFiles);
      },
      skip: noLauncherCompiler,
    );

    test(
      'startup recovery leaves a healthy install and its files untouched',
      () async {
        await staging.delete(recursive: true);
        final before = File('${install.path}/data/app.so').readAsStringSync();

        final result =
            await const ZipUpdateApplier().recoverInterruptedApply(install);
        expect(result.restoredFrom, UpdateRecoverySource.none);
        expect(result.removedLeftovers, 0);
        expect(result.recovered, isFalse);
        expect(result.foundLeftovers, isFalse);
        expect(
          File('${install.path}/data/app.so').readAsStringSync(),
          before,
        );
        expect(File('${install.path}/old_plugin.dll').existsSync(), isTrue);
        expect(
          File('${install.path}/data/flutter_assets/old_asset.txt')
              .readAsStringSync(),
          'old asset',
        );
        expect(_namesIn(parent), <String>{installName});
      },
      skip: noPowerShell,
    );
  });
}
