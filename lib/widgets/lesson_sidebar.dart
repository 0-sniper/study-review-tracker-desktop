import 'package:material_ui/material_ui.dart';

import '../models/lesson.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';
import '../core/formatting/fa_format.dart';

/// The lesson list. Deliberately has no opinion about its own width or
/// border - the caller decides that, since this same widget is reused
/// inside a fixed-width panel on wide screens and inside a Drawer on
/// narrow ones, which have different natural widths.
class LessonSidebar extends StatefulWidget {
  const LessonSidebar({
    super.key,
    required this.lessons,
    required this.statsByLessonId,
    required this.selectedLessonId,
    this.selectionActive = true,
    required this.enabled,
    required this.onSelect,
    required this.onAdd,
  });

  final List<Lesson> lessons;
  final Map<int, LessonStats> statsByLessonId;
  final int? selectedLessonId;

  /// Whether the pick should be shown at all. The selection only scopes the
  /// review tab, so a tinted row on the statistics page would promise a
  /// scope that page does not honour; the chosen lesson is still remembered.
  final bool selectionActive;

  final bool enabled;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  @override
  State<LessonSidebar> createState() => _LessonSidebarState();
}

class _LessonSidebarState extends State<LessonSidebar>
    with SingleTickerProviderStateMixin {
  final _scrollController = ScrollController();

  /// The menu opens once, when it first appears, by sliding in from its own
  /// edge while the lessons arrive one after another - a short, quiet reveal
  /// instead of a list that snaps into place. Nothing replays on rebuilds;
  /// switching layouts recreates the widget and runs it again.
  late final AnimationController _entranceController;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    )..forward();
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// One row's slice of the entrance: a small stagger so a long list reads as
  /// a cascade rather than a block, capped so the last row still lands early.
  Animation<double> _entranceOf(int index) {
    final start = (index * 0.05).clamp(0.0, 0.4);
    return CurvedAnimation(
      parent: _entranceController,
      curve: Interval(
        start,
        (start + 0.5).clamp(0.0, 1.0),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lessons = widget.lessons;
    final statsByLessonId = widget.statsByLessonId;
    final selectedLessonId = widget.selectedLessonId;
    final selectionActive = widget.selectionActive;
    final enabled = widget.enabled;
    final onSelect = widget.onSelect;
    final onAdd = widget.onAdd;
    final headerEntrance = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0, 0.45, curve: Curves.easeOutCubic),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FadeTransition(
          opacity: headerEntrance,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  'درس‌ها',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (lessons.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    faNum(lessons.length),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const Spacer(),
                IconButton.filledTonal(
                  onPressed: enabled ? onAdd : null,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  tooltip: 'افزودن درس',
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ),
        // The sidebar selection picks which lesson the *review* tab works on.
        // The statistics page is deliberately account-wide, and this line is
        // how a reader learns that instead of wondering why the highlighted
        // lesson's figures do not match the page beside it.
        FadeTransition(
          opacity: headerEntrance,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text(
              'انتخاب درس فقط روی صفحهٔ مرور اثر دارد؛ آمار برای همهٔ درس‌هاست.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        Expanded(
          child: lessons.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.menu_book_outlined,
                        size: 40,
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.6,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'هنوز درسی اضافه نشده',
                        style: theme.textTheme.titleSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'برای شروع ثبت مرورها یک درس اضافه کنید.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.tonalIcon(
                        onPressed: enabled ? onAdd : null,
                        icon: const Icon(Icons.add),
                        label: const Text('افزودن درس'),
                      ),
                    ],
                  ),
                )
              : Scrollbar(
                  controller: _scrollController,
                  thumbVisibility: true,
                  child: ListView.builder(
                    controller: _scrollController,
                    // Eight pixels of gutter and two between rows: the rows
                    // themselves carry the touch target, so no extra frame or
                    // margin is spent around them.
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 2,
                    ),
                    itemCount: lessons.length,
                    itemBuilder: (context, index) {
                      final lesson = lessons[index];
                      final stats = statsByLessonId[lesson.lessonId];
                      final isSelected =
                          selectionActive &&
                          lesson.lessonId == selectedLessonId;
                      final color = lessonColor(lesson.lessonId);
                      final summary = faStudySummary(
                        totalSeconds: stats?.totalSeconds ?? 0,
                        reviewCount: stats?.reviewCount ?? 0,
                      );
                      final entrance = _entranceOf(index);
                      final slide = Tween<Offset>(
                        begin: const Offset(-0.06, 0),
                        end: Offset.zero,
                      ).animate(entrance);

                      return FadeTransition(
                        opacity: entrance,
                        child: SlideTransition(
                          position: slide,
                          child: Semantics(
                            button: true,
                            selected: isSelected,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              curve: Curves.easeOutCubic,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? color.withValues(alpha: 0.12)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              // The row tint lives on the box above, which
                              // would swallow the tile's own ink: a transparent
                              // Material puts the splash back on top without
                              // adding a second surface.
                              child: Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  onTap: enabled
                                      ? () => onSelect(lesson.lessonId!)
                                      : null,
                                  borderRadius: BorderRadius.circular(6),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 7,
                                    ),
                                    child: Row(
                                      children: [
                                        // The lesson's colour is its identity;
                                        // one dot says as much as a large
                                        // avatar did, without the height.
                                        ExcludeSemantics(
                                          child: Container(
                                            width: 9,
                                            height: 9,
                                            decoration: BoxDecoration(
                                              color: color,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 9),
                                        Expanded(
                                          child: Text(
                                            lesson.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  color: isSelected
                                                      ? color
                                                      : null,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        // Only what a reader needs to choose:
                                        // how much has been reviewed and for
                                        // how long. Everything else about the
                                        // lesson belongs in its dialog.
                                        Flexible(
                                          child: Text(
                                            summary,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.end,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: isSelected
                                                      ? color
                                                      : theme
                                                            .colorScheme
                                                            .onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
