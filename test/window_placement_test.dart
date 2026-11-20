import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/platform/window_placement.dart';

void main() {
  group('bottomRightPosition', () {
    test('sits in the bottom-right corner of the work area', () {
      final position = bottomRightPosition(
        windowSize: const Size(380, 100),
        workArea: const Rect.fromLTWH(0, 0, 1920, 1040),
      );

      expect(position, const Offset(1920 - 380, 1040 - 100));
      expect(position.dx + 380, 1920);
      expect(position.dy + 100, 1040);
    });

    test('follows a work area that starts away from the origin', () {
      // A second monitor placed to the right of the primary one; the work area
      // explains the taskbar at the bottom.
      final position = bottomRightPosition(
        windowSize: const Size(380, 100),
        workArea: const Rect.fromLTWH(1920, -200, 2560, 1360),
      );

      expect(position, const Offset(1920 + 2560 - 380, -200 + 1360 - 100));
    });

    test(
      'a work area exactly the size of the window puts it at the corner',
      () {
        final position = bottomRightPosition(
          windowSize: const Size(380, 100),
          workArea: const Rect.fromLTWH(40, 60, 380, 100),
        );

        expect(position, const Offset(40, 60));
      },
    );
  });
}
