import './app_directory_io.dart';

Future<String> getAppDatabasePath(String fileName) =>
    getPlatformAppDatabasePath(fileName);
