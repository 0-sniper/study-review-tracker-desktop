import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../core/formatting/jalali.dart';

/// A month-grid date picker on the Iranian calendar.
///
/// Replaces `showDatePicker`, which renders a Gregorian calendar - in an app
/// whose entire interface is Persian, a student picking "۲۴ شهریور" had to
/// translate it to "September 15" first.
///
/// Returns local midnight of the chosen day, or null if dismissed.
Future<DateTime?> showJalaliDatePicker(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String title = 'انتخاب تاریخ',
}) {
  return showDialog<DateTime>(
    context: context,
    builder: (context) => _JalaliDatePickerDialog(
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      title: title,
    ),
  );
}

class _JalaliDatePickerDialog extends StatefulWidget {
  const _JalaliDatePickerDialog({
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
    required this.title,
  });

  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;
  final String title;

  @override
  State<_JalaliDatePickerDialog> createState() =>
      _JalaliDatePickerDialogState();
}

class _JalaliDatePickerDialogState extends State<_JalaliDatePickerDialog> {
  late Jalali _selected;
  late Jalali _visibleMonth;

  DateTime get _firstDay => DateTime(
        widget.firstDate.year,
        widget.firstDate.month,
        widget.firstDate.day,
      );

  DateTime get _lastDay => DateTime(
        widget.lastDate.year,
        widget.lastDate.month,
        widget.lastDate.day,
      );

  @override
  void initState() {
    super.initState();
    _selected = Jalali.fromDateTime(widget.initialDate);
    _visibleMonth = _selected.firstOfMonth;
  }

  bool _isSelectable(Jalali day) {
    final date = day.toDateTime();
    return !date.isBefore(_firstDay) && !date.isAfter(_lastDay);
  }

  void _shiftMonth(int delta) {
    setState(() => _visibleMonth = _visibleMonth.addMonths(delta).firstOfMonth);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final monthStart = _visibleMonth.firstOfMonth;
    final leadingBlanks = monthStart.weekDay - 1;
    final dayCount = monthStart.monthLength;
    final today = Jalali.now();

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'ماه بعد',
                  onPressed: () => _shiftMonth(1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Text(
                    toPersianDigits(
                      '${monthStart.monthName} ${monthStart.year}',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'ماه قبل',
                  onPressed: () => _shiftMonth(-1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final letter in Jalali.weekDayLetters)
                  Expanded(
                    child: Text(
                      letter,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                childAspectRatio: 1,
              ),
              itemCount: leadingBlanks + dayCount,
              itemBuilder: (context, index) {
                if (index < leadingBlanks) return const SizedBox.shrink();
                final day = Jalali(
                  monthStart.year,
                  monthStart.month,
                  index - leadingBlanks + 1,
                );
                final selectable = _isSelectable(day);
                final isSelected = day == _selected;
                final isToday = day == today;
                void select() => setState(() => _selected = day);

                // The grid used to speak only the day number («۲۹»): a screen
                // reader heard no month, no year and no state. The cell is one
                // labelled button now, with the visible number excluded so
                // the date is announced once, and an explicit tap action so
                // assistive technology can still pick a day.
                return Semantics(
                  button: true,
                  enabled: selectable,
                  selected: isSelected,
                  label: faDateLong(day.toDateTime()),
                  onTap: selectable ? select : null,
                  excludeSemantics: true,
                  child: Material(
                    color: isSelected
                        ? colors.primary
                        : isToday
                            ? colors.primaryContainer.withValues(alpha: 0.5)
                            : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: selectable ? select : null,
                      excludeFromSemantics: true,
                      child: Center(
                        child: Text(
                          faNum(day.day),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: isSelected
                                ? colors.onPrimary
                                : selectable
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant
                                        .withValues(alpha: 0.38),
                            fontWeight:
                                isSelected ? FontWeight.w800 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                faDateWithWeekday(_selected.toDateTime()),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: _isSelectable(_selected)
              ? () => Navigator.of(context).pop(_selected.toDateTime())
              : null,
          child: const Text('تأیید'),
        ),
      ],
    );
  }
}
