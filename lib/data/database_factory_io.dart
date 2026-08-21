import 'dart:io' show Platform;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Uses sqflite's native Android/iOS plugin on mobile and FFI only on desktop.
DatabaseFactory getPlatformDatabaseFactory() {
  if (Platform.isAndroid || Platform.isIOS) {
    return databaseFactory;
  }

  sqfliteFfiInit();
  return databaseFactoryFfi;
}
