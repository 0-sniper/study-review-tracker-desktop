import 'app_directory_io.dart'
    if (dart.library.html) 'app_directory_web.dart';

Future<String> getAppDatabasePath(String fileName) => getPlatformAppDatabasePath(fileName);
