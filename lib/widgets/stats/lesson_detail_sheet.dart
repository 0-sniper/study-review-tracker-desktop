import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/range_stats.dart';
import '../../services/analytics_service.dart';
import '../../services/completion_predictor.dart';
import '../../theme/app_theme.dart';
import '../common/stat_sparkline.dart';
import 'stats_type.dart';

/// A number that counts up to its value the first time it appears.
///
/// A dashboard's numbers are the point of the page; dropping them in at full
/// size reads as a table, counting them in reads as a readout. One shared
/// animation per instance, and it never re-runs when the page rebuilds with
/// a new window - only the first paint animates.
class CountUpText extends StatefulWidget {
  const CountUpText({
    super.key,
    required this.value,
    required this.style,
    this.format = faNum,
    this.duration = const Duration(milliseconds: 260),
  });

  /// The final number, unrounded - the formatter decides how to show it.
  final num value;
  final TextStyle style;

  /// Applied to the interpolated value each frame (default: Persian digits).
  final String Function(num) format;
  final Duration duration;

  @override
  State<CountUpText> createState() => _CountUpTextState();
}

class _CountUpTextState extends State<CountUpText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _progress;

  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _progress =
        CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _start();
  }

  /// Runs once, on the first frame that has a MediaQuery. Reading the
  /// disableAnimations flag in initState registers an inherited dependency
  /// during build, which Flutter asserts against; and a zero value has
  /// nothing to count up to.
  void _start() {
    if (_started) return;
    _started = true;
    if ((MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        widget.value == 0) {
      _controller.value = 1;
      return;
    }
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final shown = _controller.isCompleted
            ? widget.value
            : widget.value * _progress.value;
        return Text(widget.format(shown), style: widget.style);
      },
    );
  }
}

/// A lesson's own story: where its time went, how steadily it was studied,
/// and when it was last touched.
///
/// Reached from the radar, the table, or the busiest-lesson tile, so the
/// question "why is this lesson 40% of my time" has an answer one tap away
/// instead of a guess.
/// What the sheet says when the FSRS replay never reached this lesson: no
/// graded review yet, so there is no difficulty to print - and a 0.0 or a
/// blank would both read as a measurement.
const String noMemoryText =
    'برای سختی این درس هنوز مرورِ ارزیابی‌شده‌ای ثبت نشده.';

class LessonDetailSheet extends StatelessWidget {
  const LessonDetailSheet({
    super.key,
    required this.lesson,
    required this.dailyMinutes,
    required this.peakHour,
    this.memory,
    this.currentRound,
    this.roundTimeline,
    this.roundTimelines = const <int, RoundTimeline>{},
    this.targetRounds = 0,
    this.now,
  });

  final LessonRangeStats lesson;

  /// Oldest-first minutes for this lesson inside the active window.
  final List<double> dailyMinutes;

  /// Busiest hour for this lesson, or null when unknown.
  final int? peakHour;

  /// The latest review round this lesson has recorded (its position in the
  /// chain), or null when the lesson has no round-carrying review.
  final int? currentRound;

  /// The pooled Kaplan-Meier timeline for the step this lesson faces next
  /// (round [currentRound] to the one after). Null when the pool cannot
  /// answer - a missing step already means "not enough evidence" in the
  /// predictor itself.
  final RoundTimeline? roundTimeline;

  /// Every published step of the pooled curves, so the remaining queue can be
  /// added up step by step (see [CompletionPredictor.predictCompletion]).
  final Map<int, RoundTimeline> roundTimelines;

  /// How many review rounds the owner configured (`reviewIntervalsDays`
  /// length). The chain keeps going past that, but the *plan* ends there, so
  /// this - not the queue length - is what "finished" means. Zero (or a
  /// lesson already at that round) keeps the completion date out of the
  /// sheet.
  final int targetRounds;

  /// Wall-clock reference, injectable so tests can freeze "today".
  final DateTime? now;

  /// The FSRS replay's view of this lesson, from the same pass that builds
  /// [AnalyticsInsights.lessonMemory]; null means the replay never reached it
  /// (fewer graded reviews than the model needs), and the sheet says so.
  final LessonMemory? memory;

  static Future<void> show(
    BuildContext context, {
    required LessonRangeStats lesson,
    required List<double> dailyMinutes,
    required int? peakHour,
    LessonMemory? memory,
    int? currentRound,
    RoundTimeline? roundTimeline,
    Map<int, RoundTimeline> roundTimelines = const <int, RoundTimeline>{},
    int targetRounds = 0,
    DateTime? now,
  }) {
    // The app's own 300ms vocabulary, stated here instead of inherited: the
    // route keeps the framework's slide, it just stops before the budget.
    final controller = BottomSheet.createAnimationController(
      Navigator.of(context),
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 240),
        reverseDuration: Duration(milliseconds: 200),
      ),
    );
    return showModalBottomSheet<void>(
      context: context,
      transitionAnimationController: controller,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => LessonDetailSheet(
        lesson: lesson,
        dailyMinutes: dailyMinutes,
        peakHour: peakHour,
        memory: memory,
        currentRound: currentRound,
        roundTimeline: roundTimeline,
        roundTimelines: roundTimelines,
        targetRounds: targetRounds,
        now: now,
      ),
    ).whenComplete(controller.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final totalMinutes = dailyMinutes.fold<double>(0, (a, b) => a + b);
    final activeDays = dailyMinutes.where((minutes) => minutes > 0).length;
    final best = dailyMinutes.isEmpty
        ? 0.0
        : dailyMinutes.reduce((a, b) => a > b ? a : b);
    final accent = lessonColor(lesson.lessonId);
    final completionDate = currentRound == null
        ? null
        : const CompletionPredictor().predictCompletion(
            timelines: roundTimelines,
            currentRound: currentRound!,
            targetRounds: targetRounds,
            now: now ?? DateTime.now(),
          );

    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Center(
                        child: Text(
                          lesson.name.isEmpty ? '؟' : lesson.name[0],
                          style: TextStyle(
                            color: onLessonColor(accent),
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            lesson.name,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            'در این بازه',
                            style: StatsType.micro(context),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    _Metric(
                      label: 'زمان کل',
                      value: faDuration(lesson.totalSeconds),
                      accent: accent,
                    ),
                    _Metric(
                      label: 'مرور',
                      value: faNum(lesson.reviewCount),
                      accent: accent,
                    ),
                    _Metric(
                      label: 'میانگین هر مرور',
                      value: faDuration(lesson.averageSeconds),
                      accent: accent,
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Text('روند زمان', style: StatsType.chartTitle(context)),
                const SizedBox(height: 2),
                Text(
                  faDotJoin([
                    '${faNum(activeDays)} روز فعال',
                    'بهترین روز ${faNum(best.round())} دقیقه',
                  ]),
                  style: StatsType.micro(context),
                ),
                const SizedBox(height: 10),
                StatSparkline(
                  values: dailyMinutes,
                  color: accent,
                  height: 72,
                ),
                const SizedBox(height: 22),
                _Fact(
                  icon: Icons.schedule_outlined,
                  text: peakHour == null
                      ? 'ساعت اوج مشخص نیست'
                      : 'بیشترین مطالعه ساعت '
                          '${toPersianDigits(peakHour.toString().padLeft(2, '0'))}:۰۰',
                ),
                _Fact(
                  icon: Icons.event_outlined,
                  text: lesson.lastReviewed == null
                      ? 'هنوز مروری ثبت نشده'
                      : 'آخرین مرور ${faDate(lesson.lastReviewed!)}',
                ),
                _Fact(
                  icon: Icons.timelapse_outlined,
                  text: 'مجموع ${faNum(totalMinutes.round())} دقیقه در '
                      '${faNum(dailyMinutes.length)} روز',
                ),
                _Fact(
                  icon: Icons.psychology_outlined,
                  text: memory?.difficultyNote ?? noMemoryText,
                ),
                if (currentRound != null) ...[
                  _Fact(
                    icon: Icons.loop_outlined,
                    text: 'آخرین دور مرور: ${faNum(currentRound!)}',
                  ),
                  _Fact(
                    icon: Icons.route_outlined,
                    text: _roundTimingText(context, roundTimeline),
                  ),
                  if (completionDate != null)
                    _Fact(
                      icon: Icons.event_available_outlined,
                      text: 'تاریخ تقریبی اتمام: ${faDate(completionDate)}',
                    ),
                ],
                const SizedBox(height: 8),
                Text(
                  'داده‌های این پنجره برای همین درس است.',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What the user's own pooled round chains say about the step this lesson
  /// faces. Honesty is the point: a thin pool keeps its silence - the same
  /// rule the predictor itself applies - rather than a near-formed asterisk.
  static String _roundTimingText(
    BuildContext context,
    RoundTimeline? timeline,
  ) {
    final median = timeline?.medianDays;
    if (median == null) {
      return 'برای این مرحله هنوز فاصلهٔ قابل اعتمادی ثبت نشده';
    }
    var low = timeline?.lowDays;
    var high = timeline?.highDays;
    // The interval is read off the curve the median comes from, so it can
    // straddle less than a whole day on a dense history. Presentation only:
    // «۹۰٪ موارد: بین ۹ تا ۴ روز» would be nonsense, so the pair is kept
    // ordered around the median.
    if (low != null && low > median) low = median;
    if (high != null && high < median) high = median;
    final base = 'فاصلهٔ معمول تا مرور بعدی: حدود ${faNum(median.round())} روز';
    if (low == null || high == null) return base;
    return '$base (۹۰٪ موارد: ${faNum(low.round())} تا '
        '${faNum(high.round())} روز)';
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: StatsType.micro(context)),
          const SizedBox(height: 3),
          // No maxLines here: a value that does not fit wraps to a second
          // line. An ellipsis would hide the measurement itself, and at
          // 320dp even «۹د ۲۳ث» is wider than its third of the row.
          Text(
            value,
            style: StatsType.tileNumber(context, accent),
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
