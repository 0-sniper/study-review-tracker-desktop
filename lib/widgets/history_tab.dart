import 'package:flutter/material.dart';

import '../models/lesson.dart';
import '../models/review_session.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import 'confirmation_dialog.dart';

class HistoryTab extends StatefulWidget {
  const HistoryTab({
    super.key,
    required this.sessions,
    required this.lessons,
    required this.filterLessonId,
    required this.onFilterChanged,
    required this.onEdit,
    required this.onDelete,
  });

  final List<ReviewSession> sessions;
  final List<Lesson> lessons;
  final int? filterLessonId;
  final ValueChanged<int?> onFilterChanged;
  final Future<String?> Function(
    int sessionId,
    int lessonId,
    DateTime start,
    DateTime end, {
    required int durationSeconds,
    String? title,
  }) onEdit;
  final ValueChanged<int> onDelete;

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  int _sortColumnIndex = 1;
  bool _sortAscending = false;
  late List<ReviewSession> _sessions;

  @override
  void initState() {
    super.initState();
    _sessions = _sortedSessions();
  }

  @override
  void didUpdateWidget(HistoryTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.sessions, widget.sessions)) {
      _sessions = _sortedSessions();
    }
  }

  void _setSort(int columnIndex, bool ascending) {
    setState(() {
      _sortColumnIndex = columnIndex;
      _sortAscending = ascending;
      _sessions = _sortedSessions();
    });
  }

  /// Sorted once when the data or the sort order changes, not on every build.
  /// Start times are zero-padded UTC ISO-8601 strings, so lexicographic order
  /// is chronological order and no DateTime parsing is needed.
  List<ReviewSession> _sortedSessions() {
    final sessions = [...widget.sessions];
    sessions.sort((a, b) {
      final comparison = switch (_sortColumnIndex) {
        0 => (a.lessonName ?? '').compareTo(b.lessonName ?? ''),
        1 || 2 => a.startTime.compareTo(b.startTime),
        3 => a.durationSeconds.compareTo(b.durationSeconds),
        4 => (a.notes ?? '').compareTo(b.notes ?? ''),
        _ => 0,
      };
      return _sortAscending ? comparison : -comparison;
    });
    return sessions;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final desktopLayout = MediaQuery.sizeOf(context).width >= 760;
    final sessions = _sessions;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: desktopLayout
              ? Row(
                  children: [
                    Icon(Icons.history_rounded,
                        color: theme.colorScheme.primary),
                    const SizedBox(width: 10),
                    Text('تاریخچهٔ مرور', style: theme.textTheme.titleLarge),
                    const Spacer(),
                    SizedBox(width: 270, child: _lessonFilter()),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('تاریخچهٔ مرور', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 12),
                    _lessonFilter(),
                  ],
                ),
        ),
        Expanded(
          child: sessions.isEmpty
              ? Center(
                  child: Text(
                    'هنوز هیچ مرور ثبت نشده است.',
                    style: theme.textTheme.bodyLarge,
                  ),
                )
              : desktopLayout
                  ? _desktopTable(context, sessions)
                  : _mobileList(context, sessions),
        ),
      ],
    );
  }

  Widget _lessonFilter() {
    return DropdownButtonFormField<int?>(
      key: ValueKey('history-filter-${widget.filterLessonId}'),
      isExpanded: true,
      initialValue: widget.filterLessonId,
      decoration: const InputDecoration(
        labelText: 'فیلتر درس',
        prefixIcon: Icon(Icons.filter_list_rounded),
      ),
      hint: const Text('همهٔ درس‌ها'),
      items: [
        const DropdownMenuItem<int?>(value: null, child: Text('همهٔ درس‌ها')),
        ...widget.lessons.map(
          (lesson) => DropdownMenuItem<int?>(
            value: lesson.lessonId,
            child: Text(lesson.name, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
      onChanged: widget.onFilterChanged,
    );
  }

  Widget _desktopTable(BuildContext context, List<ReviewSession> sessions) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    DataColumn sortableColumn(String label, int index) {
      return DataColumn(
        label: Text(label),
        onSort: (columnIndex, ascending) => _setSort(index, ascending),
      );
    }

    return Scrollbar(
      thumbVisibility: true,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 760),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: DataTable(
                showCheckboxColumn: false,
                sortColumnIndex: _sortColumnIndex,
                sortAscending: _sortAscending,
                headingRowColor: WidgetStatePropertyAll(
                  colors.surfaceContainerHighest.withValues(alpha: 0.58),
                ),
                dataRowMinHeight: 62,
                dataRowMaxHeight: 70,
                columns: [
                  sortableColumn('درس', 0),
                  sortableColumn('تاریخ', 1),
                  sortableColumn('شروع', 2),
                  sortableColumn('مدت', 3),
                  sortableColumn('عنوان', 4),
                  const DataColumn(label: Text('عملیات')),
                ],
                rows: [
                  for (final session in sessions) _desktopRow(context, session),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  DataRow _desktopRow(BuildContext context, ReviewSession session) {
    final theme = Theme.of(context);
    final start = DateTime.parse(session.startTime);
    final end = DateTime.parse(session.endTime);
    final hasTitle = session.notes != null && session.notes!.isNotEmpty;

    return DataRow(
      cells: [
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: lessonColor(session.lessonId),
                foregroundColor: Colors.white,
                child: Text(
                  lessonInitial(session.lessonName ?? '?'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 9),
              SizedBox(
                width: 132,
                child: Text(
                  session.lessonName ?? 'درس نامشخص',
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        DataCell(Text(formatDateShort(start))),
        DataCell(Text('${formatTimeShort(start)}–${formatTimeShort(end)}')),
        DataCell(Text(formatDuration(session.durationSeconds))),
        DataCell(
          SizedBox(
            width: 190,
            child: Text(
              hasTitle ? session.notes! : '—',
              overflow: TextOverflow.ellipsis,
              style: hasTitle
                  ? null
                  : TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ),
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'ویرایش مرور',
                onPressed: session.sessionId == null
                    ? null
                    : () => _editSession(context, session),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'حذف مرور',
                color: theme.colorScheme.error,
                onPressed: () => _confirmDelete(context, session),
              ),
            ],
          ),
        ),
      ],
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
          final start = DateTime.parse(session.startTime);
          final end = DateTime.parse(session.endTime);
          final hasTitle = session.notes != null && session.notes!.isNotEmpty;
          return Card(
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              leading: CircleAvatar(
                backgroundColor: lessonColor(session.lessonId),
                foregroundColor: Colors.white,
                child: Text(
                  lessonInitial(session.lessonName ?? '?'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              title: Text(
                hasTitle
                    ? session.notes!
                    : (session.lessonName ?? 'درس نامشخص'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${session.lessonName ?? ''}  ·  ${formatDateShort(start)}  ·  '
                '${formatTimeShort(start)}–${formatTimeShort(end)}  ·  '
                '${formatDuration(session.durationSeconds)}',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: 'ویرایش مرور',
                    onPressed: session.sessionId == null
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

  Future<void> _editSession(BuildContext context, ReviewSession session) async {
    var lessonId = session.lessonId;
    // Stored timestamps are UTC. Keep editor state in local time so a user
    // editing one field does not accidentally re-save the untouched field as
    // UTC a second time.
    var start = DateTime.parse(session.startTime).toLocal();
    var end = DateTime.parse(session.endTime).toLocal();
    final titleController = TextEditingController(text: session.notes ?? '');
    final durationHoursController = TextEditingController(
      text: (session.durationSeconds ~/ 3600).toString(),
    );
    final durationMinutesController = TextEditingController(
      text: ((session.durationSeconds % 3600) ~/ 60).toString(),
    );
    final durationSecondsController = TextEditingController(
      text: (session.durationSeconds % 60).toString(),
    );
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('ویرایش مرور'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: lessonId,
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
                        setDialogState(() => lessonId = value ?? lessonId),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: titleController,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'عنوان مرور',
                      hintText: 'مثلاً مشتق — جلسهٔ ۲',
                      prefixIcon: Icon(Icons.drive_file_rename_outline_rounded),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 6),
                  _DateTimePickerTile(
                    icon: Icons.login_rounded,
                    label: 'شروع',
                    value: start,
                    onChanged: (value) => setDialogState(() => start = value),
                  ),
                  _DateTimePickerTile(
                    icon: Icons.logout_rounded,
                    label: 'پایان',
                    value: end,
                    onChanged: (value) => setDialogState(() => end = value),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: durationHoursController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'ساعت'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: durationMinutesController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'دقیقه'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: durationSecondsController,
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
                      'مدت رکورد مستقل از زمان شروع و پایان ذخیره می‌شود؛ برای جلسات متوقف‌شده آن را جداگانه اصلاح کنید.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('انصراف'),
            ),
            FilledButton.icon(
              onPressed: () async {
                final hours = int.tryParse(durationHoursController.text);
                final minutes = int.tryParse(durationMinutesController.text);
                final seconds = int.tryParse(durationSecondsController.text);
                final durationSeconds = hours == null ||
                        minutes == null ||
                        seconds == null ||
                        hours < 0 ||
                        minutes < 0 ||
                        minutes > 59 ||
                        seconds < 0 ||
                        seconds > 59
                    ? null
                    : hours * 3600 + minutes * 60 + seconds;
                if (durationSeconds == null || durationSeconds < 5) {
                  setDialogState(() => error =
                      'مدت باید عدد معتبر و حداقل ۵ ثانیه باشد. دقیقه و ثانیه باید بین ۰ تا ۵۹ باشند.');
                  return;
                }
                final message = await widget.onEdit(
                  session.sessionId!,
                  lessonId,
                  start,
                  end,
                  durationSeconds: durationSeconds,
                  title: titleController.text,
                );
                if (message == null && dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                } else if (dialogContext.mounted) {
                  setDialogState(() => error = message);
                }
              },
              icon: const Icon(Icons.save_outlined),
              label: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    titleController.dispose();
    durationHoursController.dispose();
    durationMinutesController.dispose();
    durationSecondsController.dispose();
  }

  Future<void> _confirmDelete(
      BuildContext context, ReviewSession session) async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'حذف مرور',
      message: 'این جلسهٔ مرور حذف شود؟ این عمل قابل بازگردانی نیست.',
      confirmLabel: 'حذف',
      isDestructive: true,
    );
    if (confirmed && session.sessionId != null) {
      widget.onDelete(session.sessionId!);
    }
  }
}

class _DateTimePickerTile extends StatelessWidget {
  const _DateTimePickerTile({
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
    final date = await showDatePicker(
      context: context,
      initialDate: value,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
    );
    if (time == null || !context.mounted) return;
    onChanged(
        DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(label),
      subtitle: Text('${formatDateShort(value)} · ${formatTimeShort(value)}'),
      trailing: const Icon(Icons.edit_calendar_outlined),
      onTap: () => _pick(context),
    );
  }
}
