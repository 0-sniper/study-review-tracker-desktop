import 'dart:math';

final _random = Random.secure();

String newSyncId() {
  final timestamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final entropy = _random.nextInt(1 << 32).toRadixString(36).padLeft(7, '0');
  return '$timestamp-$entropy';
}
