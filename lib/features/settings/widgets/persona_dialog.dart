import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../statistics/services/smart_recommender.dart';
import '../../statistics/services/study_archetype_service.dart';

/// The four personas' Persian names, shared by the three-dot menu handler
/// and the picker - one owner so the snackbar and the headline cannot drift
/// into different words for the same choice.
String personaLabel(StudyPersona persona) => switch (persona) {
      StudyPersona.consistencySeeker => 'پیگیر رشته',
      StudyPersona.goalOriented => 'هدف‌گرا',
      StudyPersona.balanced => 'متعادل',
      StudyPersona.catchUp => 'جبران‌گر',
    };

/// What each persona leans the ranking toward, in the reader's own numbers:
/// due-first, streak-first, neglected-first.
String personaDescription(StudyPersona persona) => switch (persona) {
      StudyPersona.consistencySeeker =>
        'چیزی که رشتهٔ روزانه را ادامه می‌دهد اول می‌آید',
      StudyPersona.goalOriented => 'مرورهای رسیده و تخلیهٔ صف اول می‌آیند',
      StudyPersona.catchUp => 'درسهای رهاشدهٔ پرخطر اول می‌آیند',
      StudyPersona.balanced =>
        'همهٔ نشانه‌ها با وزن‌های پیش‌فرض موازنه می‌شوند',
    };

/// Picks the smart recommender's persona. A *preference* question, so the
/// current choice is preselected and picking one answers immediately; the
/// measured archetype (when the pass classified one) is shown as a hint
/// under the list - «این همان چیزی است که رفتار شما می‌گوید» - and never
/// changes the choice by itself.
Future<StudyPersona?> showPersonaDialog(
  BuildContext context, {
  required StudyPersona current,
  StudyArchetype? measured,
}) {
  return showDialog<StudyPersona>(
    context: context,
    builder: (dialogContext) => PersonaDialog(
      current: current,
      measured: measured,
    ),
  );
}

class PersonaDialog extends StatelessWidget {
  const PersonaDialog({
    super.key,
    required this.current,
    this.measured,
  });

  final StudyPersona current;
  final StudyArchetype? measured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('پیش‌تنظیم پیشنهادها'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ترتیب «بعدی بخوان» با این انتخاب وزن می‌گیرد. این یک '
              'ترجیح است، نه یک قانون: هر زمان خواستید، عوض کنید.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            // RadioGroup owns the selection state; the tiles inside stay
            // plain. Picking one answers the dialog immediately.
            RadioGroup<StudyPersona>(
              groupValue: current,
              onChanged: (picked) => Navigator.of(context).pop(picked),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final persona in StudyPersona.values)
                    RadioListTile<StudyPersona>(
                      value: persona,
                      title: Text(
                        personaLabel(persona),
                        style: theme.textTheme.bodyLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        personaDescription(persona),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      dense: true,
                    ),
                ],
              ),
            ),
            if (measured != null) ...[
              const SizedBox(height: 4),
              Text(
                'اندازه‌گیری رفتار ${faNum(measured!.memberDays)} روز اخیر شما: '
                'الگوی «${measured!.title}»',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('بستن'),
        ),
      ],
    );
  }
}
