// The computed-pattern section of the statistics page: what the insights
// pass extracts from the same daily feed the charts draw. Two panels, both
// purely informative text - the archetype the last window of activity falls
// into, and the days that genuinely broke the reader's own baseline with
// their ready-to-show Persian reason.
//
// The analyzer never sees one exception: `insights.studyAnomalies` only
// carries entries that came from an explaining rule (see
// `anomaly_detector.dart`), so a panel row can display `message` as-is
// without ever reporting a day that only the forest scored.

import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../models/range_stats.dart';
import '../services/analytics_service.dart';
import '../services/anomaly_detector.dart';
import '../services/study_archetype_service.dart';
import '../../../shared/theme/app_theme.dart';
import '../../../shared/utils/time_utils.dart';
import './stats_type.dart';

/// The flagged days that actually fall inside [range].
///
/// The anomaly pass reads the whole history, so the page has to scope its
/// list the same way it scoped everything else - otherwise a card standing
/// for «۷ روز اخیر» lists a day from June. The detector's ranking is kept as
/// it is; this only removes days the window cannot own.
List<StudyAnomaly> filterAnomaliesInRange({
  required List<StudyAnomaly> anomalies,
  required StatsRange range,
  required DateTime now,
}) {
  final today = localMidnight(now);
  final start =
      range.days == null ? null : addLocalDays(today, -(range.days! - 1));
  return [
    for (final anomaly in anomalies)
      if (!localMidnight(anomaly.date).isAfter(today) &&
          (start == null || !localMidnight(anomaly.date).isBefore(start)))
        anomaly,
  ];
}

/// One card's worth of the measured pattern: the archetype summary on top
/// (when the history is long enough to deserve one) and the anomaly window
/// under it (when the pass flagged anything). Each half renders only when
/// its data exists - an empty frame would say «nothing» no better than
/// hiding it, and a section that hides entirely costs nothing to scroll past.
///
/// Both halves come from `AnalyticsInsights`, so the card can never disagree
/// with the numbers printed elsewhere on the page.
class StudyPatternSection extends StatelessWidget {
  const StudyPatternSection({
    super.key,
    required this.archetype,
    required this.anomalies,
    this.strugglingLessons = const [],
  });

  /// The winning cluster of the last window, or null when the history is
  /// too thin to classify.
  final StudyArchetype? archetype;

  /// The days the anomaly pass published. Empty stays empty; the list is
  /// already capped and ordered by the service.
  final List<StudyAnomaly> anomalies;

  /// Lessons the FSRS replay keeps losing. Same contract: already capped and
  /// ordered, and an empty list hides the panel.
  final List<StrugglingLesson> strugglingLessons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blocks = [
      if (archetype != null) _ArchetypePanel(archetype: archetype!),
      if (anomalies.isNotEmpty) AnomalyPanel(anomalies: anomalies),
      if (strugglingLessons.isNotEmpty)
        StrugglingLessonsPanel(lessons: strugglingLessons),
    ];

    /// Callers never build this with both halves missing.
    assert(blocks.isNotEmpty, 'StudyPatternSection with no content');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) ...[
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 8),
          ],
          blocks[i],
        ],
      ],
    );
  }
}

class _ArchetypePanel extends StatelessWidget {
  const _ArchetypePanel({required this.archetype});

  final StudyArchetype archetype;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: ChartColors.interactive.withValues(alpha: 0.20),
          ),
          child: const Icon(
            Icons.person_outline_rounded,
            size: 15,
            color: ChartColors.interactive,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'الگوی مطالعه',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '${archetype.title}، ${faPercent(archetype.confidence * 100)}',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                archetype.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              // What the classification actually read: the fixed lookback and
              // the active days inside it. Without this the vote share sits
              // beside a member count that looks like the whole history.
              Text(
                faInlineJoin([
                  '${faNum(archetype.windowDays)} روز اخیر',
                  '${faNum(archetype.activeDays)} روز فعال',
                ]),
                style: StatsType.micro(context),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One flagged day: its Jalali date beside the sentence the rule wrote for
/// it. The message is shown as-is (it already carries the day's own
/// numbers), so the panel and the detector cannot drift into two stories.
class AnomalyPanel extends StatelessWidget {
  const AnomalyPanel({super.key, required this.anomalies});

  final List<StudyAnomaly> anomalies;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ChartColors.amber.withValues(alpha: 0.20),
              ),
              child: const Icon(
                Icons.flag_outlined,
                size: 15,
                color: ChartColors.amber,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'روزهای نامتعارف',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final anomaly in anomalies) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  faDateWithWeekday(anomaly.date),
                  style: StatsType.micro(context),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        anomaly.message,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      // Never a diagnosis without the next step: the rule's own
                      // advice sits under its own reason.
                      Text(
                        anomaly.suggestion,
                        style: StatsType.micro(context, muted: true),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// The lessons the memory model keeps losing: the reason (lapses and the
/// wait behind them) beside the next step, in the same shape as
/// [AnomalyPanel] - never a verdict without something to do about it.
class StrugglingLessonsPanel extends StatelessWidget {
  const StrugglingLessonsPanel({super.key, required this.lessons});

  final List<StrugglingLesson> lessons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ChartColors.negative.withValues(alpha: 0.18),
              ),
              child: const Icon(
                Icons.replay_circle_filled_outlined,
                size: 15,
                color: ChartColors.negative,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'درس‌های سخت',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    'درس‌هایی که چند بار فراموش شده‌اند و هنوز جا نیفتاده‌اند.',
                    style: StatsType.micro(context, muted: true),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final lesson in lessons)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lesson.message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  lesson.difficultyNote,
                  style: StatsType.micro(context, muted: true),
                ),
                const SizedBox(height: 2),
                Text(
                  lesson.suggestion,
                  style: StatsType.micro(context, muted: true),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
