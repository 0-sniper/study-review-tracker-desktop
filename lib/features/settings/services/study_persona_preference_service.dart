import 'package:shared_preferences/shared_preferences.dart';

import '../../statistics/services/smart_recommender.dart';

/// Stores the user's chosen smart-recommendation persona on the local
/// device, the same way the daily-goal and review-schedule preferences are
/// kept: only locally, read once per aggregates refresh, and a corrupted or
/// unknown stored value falls back to the shipped default instead of
/// crashing the refresh.
///
/// This is a *preference*, deliberately separate from the measured
/// `StudyArchetype` (k-means clustering of the user's actual behaviour) - one
/// says how this user behaves, the other says how they want the ranking to
/// lean. The dialog shows the measurement as a hint; it never overwrites the
/// choice by itself.
class StudyPersonaPreferenceService {
  const StudyPersonaPreferenceService();

  static const _key = 'study_persona';

  Future<StudyPersona> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(_key);
      if (saved == null) return StudyPersona.balanced;
      for (final persona in StudyPersona.values) {
        if (persona.name == saved) return persona;
      }
      return StudyPersona.balanced;
    } catch (_) {
      return StudyPersona.balanced;
    }
  }

  Future<void> save(StudyPersona persona) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_key, persona.name);
  }
}
