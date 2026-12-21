import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the feature-first layout: no old layer-first folder may come back
/// beside `features/`, `shared/`, `core/`, `app/`, and `main.dart`.
void main() {
  test('lib uses feature-first layout with shared, core and app code', () {
    final lib = Directory('lib');
    expect(lib.existsSync(), isTrue);

    String nameOf(FileSystemEntity entity) =>
        entity.uri.pathSegments.where((part) => part.isNotEmpty).last;

    final topDirs = lib.listSync().whereType<Directory>().map(nameOf).toSet();
    expect(topDirs, {'app', 'core', 'shared', 'features'});

    for (final legacy in <String>[
      'screens',
      'widgets',
      'services',
      'models',
      'data',
      'controllers',
      'view_models',
      'windows',
      'theme',
      'config',
      'utils',
    ]) {
      expect(
        Directory('lib/$legacy').existsSync(),
        isFalse,
        reason: 'legacy layer-first folder lib/$legacy must not exist',
      );
    }

    final featureDirs = Directory('lib/features')
        .listSync()
        .whereType<Directory>()
        .map(nameOf)
        .toSet();
    expect(
      featureDirs,
      containsAll(<String>[
        'home',
        'lessons',
        'review',
        'history',
        'statistics',
        'sync',
        'reminders',
        'data_management',
        'settings',
      ]),
    );
    for (final feature in featureDirs) {
      final files = Directory('lib/features/$feature')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'));
      expect(
        files,
        isNotEmpty,
        reason: 'feature $feature must contain Dart code',
      );
    }

    final stray = lib
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .where((file) {
          final relative = file.path
              .replaceAll(r'\', '/')
              .replaceFirst(RegExp(r'^\.?/?lib/'), '');
          return relative != 'main.dart' &&
              !relative.startsWith('app/') &&
              !relative.startsWith('core/') &&
              !relative.startsWith('shared/') &&
              !relative.startsWith('features/');
        })
        .map((file) => file.path)
        .toList();
    expect(
      stray,
      isEmpty,
      reason:
          'every Dart file must live under features/, shared/, core/, app/ or main.dart',
    );

    expect(
      File('lib/features/home/screens/home_screen.dart').existsSync(),
      isTrue,
    );
    expect(
      File('lib/features/statistics/widgets/statistics_tab.dart').existsSync(),
      isTrue,
    );
    expect(
      File('lib/features/review/services/fsrs.dart').existsSync(),
      isTrue,
    );
    expect(File('lib/shared/data/app_database.dart').existsSync(), isTrue);
    expect(File('lib/core/config/app_config.dart').existsSync(), isTrue);
    expect(File('lib/app/app_view_model.dart').existsSync(), isTrue);
  });
}
