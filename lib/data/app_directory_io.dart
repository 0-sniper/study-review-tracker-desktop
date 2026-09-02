import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<String> getPlatformAppDatabasePath(String fileName) async {
  final appDir = await getApplicationSupportDirectory();
  if (!await appDir.exists()) {
    await appDir.create(recursive: true);
  }
  return p.join(appDir.path, fileName);
}
