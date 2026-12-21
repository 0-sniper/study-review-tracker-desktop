import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/features/statistics/services/study_archetype_service.dart';
import 'package:study_review_tracker/features/settings/widgets/persona_dialog.dart';

/// The persona picker: four honestly-labeled preferences, the current choice
/// preselected, the measured archetype riding along as a hint that never
/// pretends to be the choice itself.
void main() {
  Future<void> pumpDialog(
    WidgetTester tester, {
    StudyPersona current = StudyPersona.balanced,
    StudyArchetype? measured,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showPersonaDialog(
                  context,
                  current: current,
                  measured: measured,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('lists every persona with its Persian label and description', (
    tester,
  ) async {
    await pumpDialog(tester);

    for (final persona in StudyPersona.values) {
      expect(
        find.text(personaLabel(persona)),
        findsOneWidget,
        reason: persona.name,
      );
      expect(
        find.textContaining(personaDescription(persona)),
        findsOneWidget,
        reason: persona.name,
      );
    }
  });
  testWidgets('the current choice is the checked radio', (tester) async {
    await pumpDialog(tester, current: StudyPersona.catchUp);

    // RadioGroup owns the selection state; read it there.
    final group = tester.widget<RadioGroup<StudyPersona>>(
      find.byType(RadioGroup<StudyPersona>),
    );
    expect(group.groupValue, StudyPersona.catchUp);
  });

  testWidgets('picking a persona answers the dialog with it', (tester) async {
    StudyPersona? answered;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  answered = await showPersonaDialog(
                    context,
                    current: StudyPersona.balanced,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(personaLabel(StudyPersona.goalOriented)));
    await tester.pumpAndSettle();

    expect(answered, StudyPersona.goalOriented);
  });

  testWidgets('the measured archetype shows as a hint with its day count', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      measured: const StudyArchetype(
        kind: ArchetypeKind.habitual,
        confidence: 0.8,
        title: 'عادتی',
        description: 'الگوی عادتی',
        memberDays: 12,
        windowDays: 90,
        activeDays: 12,
      ),
    );

    expect(find.textContaining('۱۲ روز اخیر'), findsOneWidget);
    expect(find.textContaining('«عادتی»'), findsOneWidget);
  });

  testWidgets('no measurement means no hint line', (tester) async {
    await pumpDialog(tester);

    expect(find.textContaining('روز اخیر'), findsNothing);
  });

  testWidgets('closing without a pick answers null', (tester) async {
    StudyPersona? answered;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  answered = await showPersonaDialog(
                    context,
                    current: StudyPersona.balanced,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('بستن'));
    await tester.pumpAndSettle();

    expect(answered, isNull);
  });
}
