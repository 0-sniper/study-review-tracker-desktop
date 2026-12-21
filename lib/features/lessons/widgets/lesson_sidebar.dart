import 'package:flutter/material.dart';

import '../../../shared/models/lesson.dart';
import '../../../shared/models/statistics.dart';
import '../../../shared/theme/app_theme.dart';
import '../../../core/formatting/fa_format.dart';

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

class _LessonSidebarState extends State<LessonSidebar> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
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
        // The sidebar selection picks which lesson the *review* tab works on.
        // The statistics page is deliberately account-wide, and this line is
        // how a reader learns that instead of wondering why the highlighted
        // lesson's figures do not match the page beside it.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            'انتخاب درس فقط روی صفحهٔ مرور اثر دارد؛ آمار برای همهٔ درس‌هاست.',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    itemCount: lessons.length,
                    itemBuilder: (context, index) {
                      final lesson = lessons[index];
                      final stats = statsByLessonId[lesson.lessonId];
                      final isSelected = selectionActive &&
                          lesson.lessonId == selectedLessonId;
                      final color = lessonColor(lesson.lessonId);

                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 170),
                        curve: Curves.easeOut,
                        margin: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? color.withValues(alpha: 0.15)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: BorderDirectional(
                            start: BorderSide(
                              color: isSelected ? color : Colors.transparent,
                              width: 4,
                            ),
                          ),
                        ),
                        // The row's tint is painted by the box above, which
                        // would swallow the tile's own ink: a transparent
                        // Material puts the splash back on top without
                        // changing the layout.
                        child: Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            selected: false,
                            enabled: enabled,
                            leading: CircleAvatar(
                              backgroundColor: color,
                              foregroundColor: onLessonColor(color),
                              child: Text(
                                lessonInitial(lesson.name),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            title: Text(
                              lesson.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: isSelected ? color : null,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              faStudySummary(
                                totalSeconds: stats?.totalSeconds ?? 0,
                                reviewCount: stats?.reviewCount ?? 0,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => onSelect(lesson.lessonId!),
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
