import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../core/layout/app_breakpoints.dart';
import '../../review/data/review_repository.dart' show SessionSort;
import '../../../shared/models/lesson.dart';
import '../../../shared/models/review_session.dart';
import '../../../shared/theme/app_theme.dart';
import '../../../shared/utils/time_utils.dart';
import '../../../app/app_view_model.dart';
import '../../../shared/widgets/common/async_state_view.dart';
import '../../../shared/widgets/common/jalali_date_picker.dart';
import '../../../shared/widgets/confirmation_dialog.dart';

/// Review history.
///
/// The desktop view used to be a `DataTable` inside a `SingleChildScrollView`,
/// which builds every row on every rebuild - at a few thousand sessions that is
/// tens of thousands of widgets per frame, and the header scrolled away with
/// the body. It is now a pinned header over a `ListView.builder`, fed one page
/// at a time by [AppViewModel], with filtering and sorting done in SQL.
class HistoryTab extends StatefulWidget {
  const HistoryTab({
    super.key,
    required this.viewModel,
    required this.onMessage,
  });

  final AppViewModel viewModel;
  final void Function(String message) onMessage;

  @override
  State<HistoryTab> createState() => HistoryTabState();
}

class HistoryTabState extends State<HistoryTab> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final Set<int> _selected = <int>{};
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _searchController.text = widget.viewModel.historyQuery;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// Called from the Ctrl+F shortcut in HomeScreen.
  void focusSearch() => _searchFocusNode.requestFocus();

  void _onSearchChanged(String value) {
    // Every keystroke would otherwise be a COUNT plus a page query.
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 300),
      () => widget.viewModel.setHistoryQuery(value),
    );
  }

  void _toggleSelection(int sessionId) {
    setState(() {
      if (!_selected.remove(sessionId)) _selected.add(sessionId);
    });
  }

  void _clearSelection() => setState(_selected.clear);

  Future<void> _markSelected({required bool countsAsReview}) async {
    final ids = _selected.toList(growable: false);
    final error = await widget.viewModel.markSessionsAsReview(
      ids,
      countsAsReview: countsAsReview,
    );
    if (!mounted) return;
    _clearSelection();
    widget.onMessage(
      error ??
          (countsAsReview
              ? '${faNum(ids.length)} جلسه به صف مرور اضافه شد.'
              : '${faNum(ids.length)} جلسه از صف مرور برداشته شد.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;
    final desktopLayout =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.narrow;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildToolbar(context, desktopLayout: desktopLayout),
        if (_selected.isNotEmpty) _buildSelectionBar(context),
        Expanded(child: _buildBody(context, desktopLayout: desktopLayout)),
        if (viewModel.historyPageCount > 1) _buildPager(context),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context, {required bool desktopLayout}) {
    final theme = Theme.of(context);
    final viewModel = widget.viewModel;

    final search = TextField(
      controller: _searchController,
      focusNode: _searchFocusNode,
      onChanged: _onSearchChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: 'جست‌وجو در عنوان مرور یا نام، دسته و توضیح درس',
        prefixIcon: const Icon(Icons.search_rounded),
        isDense: true,
        suffixIcon: _searchController.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'پاک‌کردن جست‌وجو',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () {
                  _searchController.clear();
                  widget.viewModel.setHistoryQuery('');
                  setState(() {});
                },
              ),
      ),
    );

    final rangeButton = OutlinedButton.icon(
      onPressed: () => _chooseDateRange(context),
      icon: const Icon(Icons.date_range_outlined, size: 18),
      label: Text(_rangeLabel()),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The sheet opens the way the review and statistics pages do: the
          // page's name is a quiet overline and the headline is the number
          // this page is about - how many sessions are in view. The old row
          // set the name at title size and left the count at caption size, so
          // the screen never stated its own scope.
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'تاریخچهٔ مرور',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          faNum(viewModel.historyTotal),
                          key: const Key('history-session-total'),
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontSize: 34,
                            height: 1.05,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 6),
                          child: Text(
                            'جلسه',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (viewModel.hasHistoryFilters)
                TextButton.icon(
                  onPressed: () {
                    _searchController.clear();
                    widget.viewModel.clearHistoryFilters();
                    setState(() {});
                  },
                  icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                  label: const Text('حذف فیلترها'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 12),
          if (desktopLayout)
            Row(
              children: [
                Expanded(flex: 3, child: search),
                const SizedBox(width: 10),
                SizedBox(width: 230, child: _lessonFilter()),
                const SizedBox(width: 10),
                rangeButton,
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                search,
                const SizedBox(height: 10),
                _lessonFilter(),
                const SizedBox(height: 10),
                rangeButton,
              ],
            ),
        ],
      ),
    );
  }

  String _rangeLabel() {
    final from = widget.viewModel.historyFrom;
    final to = widget.viewModel.historyTo;
    if (from == null && to == null) return 'بازهٔ زمانی';
    if (from != null && to != null) {
      // `historyTo` is stored as an exclusive upper bound (midnight of the day
      // after), so the label shows the day the user actually picked.
      return '${faDate(from)} تا ${faDate(addLocalDays(to, -1))}';
    }
    if (from != null) return 'از ${faDate(from)}';
    return 'تا ${faDate(addLocalDays(to!, -1))}';
  }

  Widget _lessonFilter() {
    final viewModel = widget.viewModel;
    return DropdownButtonFormField<int?>(
      key: ValueKey('history-filter-${viewModel.historyFilterLessonId}'),
      isExpanded: true,
      initialValue: viewModel.historyFilterLessonId,
      decoration: const InputDecoration(
        labelText: 'فیلتر درس',
        prefixIcon: Icon(Icons.filter_list_rounded),
        isDense: true,
      ),
      hint: const Text('همهٔ درس‌ها'),
      // Archived lessons keep their rows in this list, so the filter has to
      // reach them as well: after a draft's lesson was archived, a filter still
      // set on it found no matching item and the whole tab threw. The picker
      // for new study stays active-only; this one reads history.
      items: [
        const DropdownMenuItem<int?>(value: null, child: Text('همهٔ درس‌ها')),
        for (final lesson in [
          ...viewModel.lessons,
          ...viewModel.archivedLessons,
        ])
          DropdownMenuItem<int?>(
            value: lesson.lessonId,
            child: Text(lesson.name, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: viewModel.setHistoryFilter,
    );
  }

  Future<void> _chooseDateRange(BuildContext context) async {
    final viewModel = widget.viewModel;
    final now = DateTime.now();
    final from = await showJalaliDatePicker(
      context,
      title: 'از تاریخ',
      initialDate: viewModel.historyFrom ?? addLocalDays(now, -30),
      firstDate: DateTime(2015),
      lastDate: now,
    );
    if (from == null || !context.mounted) return;
    final to = await showJalaliDatePicker(
      context,
      title: 'تا تاریخ',
      initialDate: viewModel.historyTo == null
          ? now
          : addLocalDays(viewModel.historyTo!, -1),
      firstDate: from,
      lastDate: now,
    );
    if (to == null) return;
    // Upper bound is exclusive, so the chosen day is included in full.
    await viewModel.setHistoryDateRange(
      localMidnight(from),
      addLocalDays(localMidnight(to), 1),
    );
  }

  Widget _buildSelectionBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(24, 0, 24, 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'لغو انتخاب',
            icon: const Icon(Icons.close_rounded),
            onPressed: _clearSelection,
          ),
          const SizedBox(width: 4),
          Text('${faNum(_selected.length)} جلسه انتخاب شده'),
          const Spacer(),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _markSelected(countsAsReview: true),
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: const Text('افزودن به صف مرور'),
              ),
              OutlinedButton.icon(
                onPressed: () => _markSelected(countsAsReview: false),
                icon: const Icon(Icons.playlist_remove_rounded, size: 18),
                label: const Text('حذف از صف مرور'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, {required bool desktopLayout}) {
    final viewModel = widget.viewModel;
    final sessions = viewModel.historySessions;

    if (viewModel.isHistoryLoading && sessions.isEmpty) {
      return const SkeletonList(count: 6, itemHeight: 62);
    }
    if (sessions.isEmpty) {
      return EmptyStateView(
        icon: viewModel.hasHistoryFilters
            ? Icons.search_off_rounded
            : Icons.history_toggle_off_rounded,
        title: viewModel.hasHistoryFilters
            ? 'جلسه‌ای با این فیلترها پیدا نشد'
            : 'هنوز هیچ مروری ثبت نشده است',
        message: viewModel.hasHistoryFilters
            ? 'بازهٔ زمانی یا عبارت جست‌وجو را تغییر دهید.'
            : 'اولین جلسهٔ مرور را از تب «مرور» شروع کنید.',
        actionLabel: viewModel.hasHistoryFilters ? 'حذف فیلترها' : null,
        onAction: viewModel.hasHistoryFilters
            ? () {
                _searchController.clear();
                viewModel.clearHistoryFilters();
                setState(() {});
              }
            : null,
      );
    }

    return desktopLayout
        ? _desktopTable(context, sessions)
        : _mobileList(context, sessions);
  }

  // --- Desktop: a pinned header over a virtualized body ---

  static const List<int> _columnFlex = [3, 2, 2, 2, 4];

  Widget _desktopTable(BuildContext context, List<ReviewSession> sessions) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Container(
              key: const Key('history-table-header'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: colors.outlineVariant),
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    child: Checkbox(
                      value: _selected.isNotEmpty &&
                          sessions.every(
                            (s) => _selected.contains(s.sessionId),
                          ),
                      tristate: true,
                      onChanged: (value) => setState(() {
                        if (value ?? false) {
                          _selected.addAll(
                            sessions.map((s) => s.sessionId).whereType<int>(),
                          );
                        } else {
                          _selected.clear();
                        }
                      }),
                    ),
                  ),
                  _headerCell('درس', SessionSort.lesson, _columnFlex[0]),
                  _headerCell('تاریخ', SessionSort.startTime, _columnFlex[1]),
                  Expanded(
                    flex: _columnFlex[2],
                    child: Text(
                      'شروع تا پایان',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  _headerCell('مدت', SessionSort.duration, _columnFlex[3]),
                  _headerCell('عنوان', SessionSort.title, _columnFlex[4]),
                  const SizedBox(width: 108, child: Text('')),
                ],
              ),
            ),
            Expanded(
              child: Scrollbar(
                thumbVisibility: true,
                child: ListView.separated(
                  itemCount: sessions.length,
                  separatorBuilder: (context, index) => Divider(
                    height: 1,
                    color: colors.outlineVariant.withValues(alpha: 0.6),
                  ),
                  itemBuilder: (context, index) =>
                      _desktopRow(context, sessions[index]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _headerCell(String label, SessionSort sort, int flex) {
    final viewModel = widget.viewModel;
    final theme = Theme.of(context);
    final isActive = viewModel.historySort == sort;
    return Expanded(
      flex: flex,
      child: InkWell(
        onTap: () => viewModel.setHistorySort(
          sort,
          isActive ? !viewModel.historyAscending : false,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isActive
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isActive)
                Icon(
                  viewModel.historyAscending
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  size: 14,
                  color: theme.colorScheme.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Compact "مرور ۲" badge for rows born as queue completions
  /// (`queueReviewNo != null`); the number is that session chain's own review
  /// count. A reading the recorder merely ticked into the queue wears no
  /// badge, because only the queue writes that number.
  ///
  /// Smaller and quieter than a chip on purpose: no tall outlined box
  /// competing with the queue-flag icon, and air on its end so it never
  /// touches the date column.
  Widget _reviewTag(BuildContext context, int number) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8, end: 8),
      child: Semantics(
        label: 'مرور از صف مرور، بار ${faNum(number)}',
        excludeSemantics: true,
        child: Tooltip(
          message:
              'این جلسه از طریق صف مرور ثبت شده است (بار ${faNum(number)})',
          child: Container(
            padding: const EdgeInsetsDirectional.fromSTEB(5, 1, 5, 1),
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.08),
              border: Border.all(color: colors.primary.withValues(alpha: 0.30)),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'مرور',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.primary,
                    fontSize: 12,
                    height: 1.4,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 3),
                Text(
                  faNum(number),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.primary.withValues(alpha: 0.75),
                    fontSize: 12,
                    height: 1.4,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _desktopRow(BuildContext context, ReviewSession session) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final start = parseStoredLocalTime(session.startTime);
    final end = parseStoredLocalTime(session.endTime);
    final hasTitle = session.notes != null && session.notes!.isNotEmpty;
    final sessionId = session.sessionId;
    final isSelected = sessionId != null && _selected.contains(sessionId);

    return Material(
      color: isSelected
          ? colors.primaryContainer.withValues(alpha: 0.28)
          : Colors.transparent,
      // The row is the target, not just its 20px checkbox: a desktop table
      // that answers the mouse anywhere on the line - a hover tint, a click
      // cursor, and a tap that toggles the selection.
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: sessionId == null ? null : () => _toggleSelection(sessionId),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                child: Checkbox(
                  value: isSelected,
                  onChanged: sessionId == null
                      ? null
                      : (_) => _toggleSelection(sessionId),
                ),
              ),
              Expanded(
                flex: _columnFlex[0],
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 15,
                      backgroundColor: lessonColor(session.lessonId),
                      foregroundColor:
                          onLessonColor(lessonColor(session.lessonId)),
                      child: Text(
                        lessonInitial(session.lessonName ?? '?'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(width: 9),
                    // Loose, not Expanded: the badge hugs the lesson name and the
                    // free space falls before the date column, so the badge never
                    // reads as part of the date cell.
                    Flexible(
                      child: Text(
                        session.lessonName ?? 'درس نامشخص',
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (session.queueReviewNo != null)
                      _reviewTag(context, session.queueReviewNo!),
                  ],
                ),
              ),
              Expanded(flex: _columnFlex[1], child: Text(faDate(start))),
              Expanded(
                flex: _columnFlex[2],
                // One LTR run, so the start time always appears first. Left to the
                // ambient RTL direction this rendered as "۰۹:۳۹–۰۸:۴۸".
                child: Text(faTimeRange(start, end)),
              ),
              Expanded(
                flex: _columnFlex[3],
                child: Text(faDuration(session.durationSeconds)),
              ),
              Expanded(
                flex: _columnFlex[4],
                child: Row(
                  children: [
                    if (session.countsAsReview)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: Tooltip(
                          message: 'در صف مرور',
                          child: Icon(
                            Icons.event_repeat_rounded,
                            size: 16,
                            color: colors.primary,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        hasTitle ? session.notes! : '—',
                        overflow: TextOverflow.ellipsis,
                        style: hasTitle
                            ? null
                            : TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 108,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: 'ویرایش مرور',
                      visualDensity: VisualDensity.compact,
                      onPressed: sessionId == null
                          ? null
                          : () => _editSession(context, session),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'حذف مرور',
                      visualDensity: VisualDensity.compact,
                      color: colors.error,
                      onPressed: () => _confirmDelete(context, session),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mobileList(BuildContext context, List<ReviewSession> sessions) {
    final theme = Theme.of(context);
    return Scrollbar(
      thumbVisibility: true,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 156),
        itemCount: sessions.length,
        separatorBuilder: (context, index) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final session = sessions[index];
          final start = parseStoredLocalTime(session.startTime);
          final end = parseStoredLocalTime(session.endTime);
          final hasTitle = session.notes != null && session.notes!.isNotEmpty;
          final sessionId = session.sessionId;

          return Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 7,
              ),
              leading: CircleAvatar(
                backgroundColor: lessonColor(session.lessonId),
                foregroundColor: onLessonColor(lessonColor(session.lessonId)),
                child: Text(
                  lessonInitial(session.lessonName ?? '?'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              title: Row(
                children: [
                  if (session.countsAsReview)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: Tooltip(
                        message: 'در صف مرور',
                        child: Icon(
                          Icons.event_repeat_rounded,
                          size: 15,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      hasTitle
                          ? session.notes!
                          : (session.lessonName ?? 'درس نامشخص'),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (session.queueReviewNo != null)
                    _reviewTag(context, session.queueReviewNo!),
                ],
              ),
              subtitle: Text(
                faInlineJoin([
                  // The title already names the lesson when there is no note.
                  if (hasTitle) session.lessonName ?? '',
                  faDate(start),
                  faTimeRange(start, end),
                  faDuration(session.durationSeconds),
                ]),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: 'ویرایش مرور',
                    onPressed: sessionId == null
                        ? null
                        : () => _editSession(context, session),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'حذف',
                    onPressed: () => _confirmDelete(context, session),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPager(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = widget.viewModel;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'صفحهٔ قبل',
            onPressed: viewModel.historyPage == 0
                ? null
                : () => viewModel.setHistoryPage(viewModel.historyPage - 1),
            icon: const Icon(Icons.chevron_right_rounded),
          ),
          Text(
            'صفحهٔ ${faNum(viewModel.historyPage + 1)} از '
            '${faNum(viewModel.historyPageCount)}',
            style: theme.textTheme.bodySmall,
          ),
          IconButton(
            tooltip: 'صفحهٔ بعد',
            onPressed: viewModel.historyPage >= viewModel.historyPageCount - 1
                ? null
                : () => viewModel.setHistoryPage(viewModel.historyPage + 1),
            icon: const Icon(Icons.chevron_left_rounded),
          ),
        ],
      ),
    );
  }

  Future<void> _editSession(BuildContext context, ReviewSession session) async {
    // The editor's lesson picker lists the active lessons, but the session
    // being edited may belong to one archived since. A dropdown whose value
    // has no item throws while building, so the session's own lesson is added
    // back; every other archived lesson stays out of the picker.
    final lessonChoices = <Lesson>[
      ...widget.viewModel.lessons,
      ...widget.viewModel.archivedLessons.where(
        (lesson) => lesson.lessonId == session.lessonId,
      ),
    ];
    final result = await showDialog<_SessionEditResult>(
      context: context,
      builder: (dialogContext) => _SessionEditDialog(
        session: session,
        lessons: lessonChoices,
      ),
    );
    if (result == null) return;
    final error = await widget.viewModel.updateReviewSession(
      session.sessionId!,
      result.lessonId,
      result.start,
      result.end,
      durationSeconds: result.durationSeconds,
      title: result.title,
      countsAsReview: result.countsAsReview,
    );
    if (error != null) widget.onMessage(error);
  }

  Future<void> _confirmDelete(
    BuildContext context,
    ReviewSession session,
  ) async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'حذف مرور',
      message: 'این جلسهٔ مرور حذف شود؟ این عمل قابل بازگردانی نیست.',
      confirmLabel: 'حذف',
      isDestructive: true,
    );
    if (!confirmed || session.sessionId == null) return;
    final error = await widget.viewModel.deleteReviewSession(
      session.sessionId!,
    );
    if (error != null) widget.onMessage(error);
  }
}

class _SessionEditResult {
  const _SessionEditResult({
    required this.lessonId,
    required this.start,
    required this.end,
    required this.durationSeconds,
    required this.title,
    required this.countsAsReview,
  });

  final int lessonId;
  final DateTime start;
  final DateTime end;
  final int durationSeconds;
  final String? title;
  final bool countsAsReview;
}

/// The session editor, lifted out of a 120-line closure inside the tab so its
/// controllers have a real lifecycle and it can be tested on its own.
class _SessionEditDialog extends StatefulWidget {
  const _SessionEditDialog({required this.session, required this.lessons});

  final ReviewSession session;
  final List<Lesson> lessons;

  @override
  State<_SessionEditDialog> createState() => _SessionEditDialogState();
}

class _SessionEditDialogState extends State<_SessionEditDialog> {
  late int _lessonId;
  late DateTime _start;
  late DateTime _end;
  late bool _countsAsReview;
  late final TextEditingController _titleController;
  late final TextEditingController _hoursController;
  late final TextEditingController _minutesController;
  late final TextEditingController _secondsController;
  String? _error;

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    _lessonId = session.lessonId;
    // Stored timestamps are UTC. Keep editor state in local time so editing one
    // field does not accidentally re-save an untouched field as UTC twice.
    _start = parseStoredLocalTime(session.startTime);
    _end = parseStoredLocalTime(session.endTime);
    _countsAsReview = session.countsAsReview;
    _titleController = TextEditingController(text: session.notes ?? '');
    _hoursController = TextEditingController(
      text: (session.durationSeconds ~/ 3600).toString(),
    );
    _minutesController = TextEditingController(
      text: ((session.durationSeconds % 3600) ~/ 60).toString(),
    );
    _secondsController = TextEditingController(
      text: (session.durationSeconds % 60).toString(),
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _hoursController.dispose();
    _minutesController.dispose();
    _secondsController.dispose();
    super.dispose();
  }

  void _submit() {
    // The boxes accept the digits the user's keyboard produces; a value
    // that is not a number stays null and keeps the message below rather
    // than being read as zero.
    final hours = parseFaInt(_hoursController.text);
    final minutes = parseFaInt(_minutesController.text);
    final seconds = parseFaInt(_secondsController.text);
    final valid = hours != null &&
        minutes != null &&
        seconds != null &&
        hours >= 0 &&
        minutes >= 0 &&
        minutes <= 59 &&
        seconds >= 0 &&
        seconds <= 59;
    final durationSeconds =
        valid ? hours * 3600 + minutes * 60 + seconds : null;
    if (durationSeconds == null || durationSeconds < 5) {
      setState(
        () => _error =
            'مدت باید عدد معتبر و حداقل ۵ ثانیه باشد. دقیقه و ثانیه باید بین ۰ تا ۵۹ باشند.',
      );
      return;
    }
    if (!_end.isAfter(_start)) {
      setState(() => _error = 'زمان پایان باید بعد از زمان شروع باشد.');
      return;
    }
    Navigator.of(context).pop(
      _SessionEditResult(
        lessonId: _lessonId,
        start: _start,
        end: _end,
        durationSeconds: durationSeconds,
        title: _titleController.text,
        countsAsReview: _countsAsReview,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('ویرایش مرور'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: _lessonId,
                decoration: const InputDecoration(labelText: 'درس'),
                items: widget.lessons
                    .where((lesson) => lesson.lessonId != null)
                    .map(
                      (lesson) => DropdownMenuItem(
                        value: lesson.lessonId,
                        child: Text(lesson.name),
                      ),
                    )
                    .toList(),
                onChanged: (value) =>
                    setState(() => _lessonId = value ?? _lessonId),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleController,
                autofocus: true,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'عنوان مرور',
                  hintText: 'مثلاً مشتق، جلسهٔ ۲',
                  prefixIcon: Icon(Icons.drive_file_rename_outline_rounded),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 6),
              JalaliDateTimeTile(
                icon: Icons.login_rounded,
                label: 'شروع',
                value: _start,
                onChanged: (value) => setState(() => _start = value),
              ),
              JalaliDateTimeTile(
                icon: Icons.logout_rounded,
                label: 'پایان',
                value: _end,
                onChanged: (value) => setState(() => _end = value),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _hoursController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'ساعت'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _minutesController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'دقیقه'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _secondsController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'ثانیه'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  'مدت رکورد مستقل از زمان شروع و پایان ذخیره می‌شود؛ برای '
                  'جلسات متوقف‌شده آن را جداگانه اصلاح کنید.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _countsAsReview,
                onChanged: (value) => setState(() => _countsAsReview = value),
                title: const Text('این جلسه در صف مرور محاسبه شود'),
                subtitle: const Text(
                  'فاصله‌های مرور از زمان پایان همین جلسه شمرده می‌شوند.',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('انصراف'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.save_outlined),
          label: const Text('ذخیره'),
        ),
      ],
    );
  }
}

/// A date+time row that opens the Jalali picker instead of the Gregorian one.
class JalaliDateTimeTile extends StatelessWidget {
  const JalaliDateTimeTile({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final DateTime value;
  final ValueChanged<DateTime> onChanged;

  Future<void> _pick(BuildContext context) async {
    final date = await showJalaliDatePicker(
      context,
      initialDate: value,
      firstDate: DateTime(2015),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      title: label,
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
    );
    if (time == null) return;
    onChanged(
      DateTime(date.year, date.month, date.day, time.hour, time.minute),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(label),
      subtitle: Text(faInlineJoin([faDate(value), faTime(value)])),
      trailing: const Icon(Icons.edit_calendar_outlined),
      onTap: () => _pick(context),
    );
  }
}
