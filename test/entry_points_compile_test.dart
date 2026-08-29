import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/main.dart';
import 'package:study_review_tracker/screens/home_screen.dart';
import 'package:study_review_tracker/services/export_service.dart';
import 'package:study_review_tracker/widgets/sync_center_dialog.dart';
import 'package:study_review_tracker/windows/review_overlay.dart';

/// `flutter analyze` does not type-check every file the way the compiler does,
/// and the Windows toolchain is not always available to run `flutter build`.
/// Importing each entry point forces the test compiler to resolve the whole
/// widget/service graph, so a broken reference fails here rather than at the
/// first real build.
void main() {
  test('every entry point resolves and compiles', () {
    expect(StudyReviewTrackerApp, isNotNull);
    expect(HomeScreen, isNotNull);
    expect(ReviewOverlayApp, isNotNull);
    expect(SyncCenterDialog, isNotNull);
    expect(ExportService, isNotNull);
  });
}
