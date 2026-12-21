// The persisted persona preference: defaults, round-trip, and what a
// corrupted stored value must do (fall back, never crash the refresh).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/features/settings/services/study_persona_preference_service.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('an empty store reads the shipped default', () async {
    final persona = const StudyPersonaPreferenceService().load();
    expect(await persona, StudyPersona.balanced);
  });

  test('a saved persona survives a fresh load', () async {
    final service = const StudyPersonaPreferenceService();
    await service.save(StudyPersona.catchUp);

    expect(await service.load(), StudyPersona.catchUp);
  });

  test('every enum value round-trips', () async {
    final service = const StudyPersonaPreferenceService();
    for (final persona in StudyPersona.values) {
      await service.save(persona);
      expect(await service.load(), persona, reason: persona.name);
    }
  });

  test('an unknown stored name falls back instead of throwing', () async {
    SharedPreferences.setMockInitialValues({'study_persona': 'nightOwl'});
    expect(
      await const StudyPersonaPreferenceService().load(),
      StudyPersona.balanced,
    );
  });
}
