import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/utils/time_utils.dart';

void main() {
  test('formats review elapsed time consistently', () {
    expect(formatHms(const Duration(hours: 1, minutes: 2, seconds: 3)), '01:02:03');
    expect(formatHms(const Duration(seconds: 9)), '00:00:09');
  });
}
