import 'dart:io';

import 'package:flutter/services.dart';

/// The app's own typeface, for any test that measures or photographs text.
///
/// Without it the test font's square glyphs stand in for Vazirmatn, and a
/// golden of Persian text is a golden of boxes.
Future<void> loadAppFonts() async {
  final loader = FontLoader('Vazirmatn');
  var loaded = false;
  for (final path in const [
    'fonts/Vazirmatn-Regular.ttf',
    'fonts/Vazirmatn-Bold.ttf',
  ]) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loader.addFont(
      file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
    );
    loaded = true;
  }
  if (loaded) await loader.load();
}

/// The Material icon font lives in the Flutter SDK, outside the app bundle.
Future<void> loadMaterialIcons() async {
  var directory = File(Platform.resolvedExecutable).parent;
  for (var depth = 0; depth < 8; depth++) {
    final candidate = File(
      '${directory.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (candidate.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
          candidate.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await loader.load();
      return;
    }
    directory = directory.parent;
  }
}
