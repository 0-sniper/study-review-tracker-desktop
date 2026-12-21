import 'dart:math' show min;

import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../shared/data/exceptions.dart';
import '../../../shared/models/lesson.dart';
import '../../../shared/services/validators.dart';
import '../../../app/app_view_model.dart';
import '../../../shared/widgets/common/jalali_date_picker.dart';

/// Shows the manual review-entry dialog. Returns true if a session was
/// saved, false/null if cancelled.
Future<bool?> showManualReviewDialog(
  BuildContext context, {
  required AppViewModel viewModel,
  required List<Lesson> lessons,
  int? initialLessonId,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => _ManualReviewDialog(
      viewModel: viewModel,
      lessons: lessons,
      initialLessonId: initialLessonId,
    ),
  );
}

class _ManualReviewDialog extends StatefulWidget {
  const _ManualReviewDialog({
    required this.viewModel,
    required this.lessons,
    this.initialLessonId,
  });

  final AppViewModel viewModel;
  final List<Lesson> lessons;
  final int? initialLessonId;

  @override
  State<_ManualReviewDialog> createState() => _ManualReviewDialogState();
}

class _ManualReviewDialogState extends State<_ManualReviewDialog> {
  int? _lessonId;
  DateTime _date = DateTime.now();
  late TimeOfDay _startTime;
  late TimeOfDay _endTime;
  final _notesController = TextEditingController();
  String? _errorText;
  bool _saving = false;
  bool _countsAsReview = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _startTime = TimeOfDay.fromDateTime(
      now.subtract(const Duration(minutes: 30)),
    );
    _endTime = TimeOfDay.fromDateTime(now);
    // `initialLessonId` can name a lesson the user archived since - a recovered
    // draft selects one. The picker lists active lessons only, and a dropdown
    // value with no matching item throws while building, so an id this dialog
    // cannot offer falls back to the first active lesson instead of taking the
    // dialog down.
    final initial = widget.initialLessonId;
    final known = widget.lessons.any((lesson) => lesson.lessonId == initial);
    _lessonId = known
        ? initial
        : (widget.lessons.isNotEmpty ? widget.lessons.first.lessonId : null);
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  DateTime _combine(TimeOfDay time) {
    return DateTime(_date.year, _date.month, _date.day, time.hour, time.minute);
  }

  Future<void> _pickDate() async {
    final picked = await showJalaliDatePicker(
      context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 365 * 5)),
      lastDate: DateTime.now(),
      title: 'تاریخ مرور',
    );
    if (picked == null || !mounted) return;
    setState(() => _date = picked);
  }

  Future<void> _pickTime({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _startTime : _endTime,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isStart) {
        _startTime = picked;
      } else {
        _endTime = picked;
      }
    });
  }

  Future<void> _save() async {
    setState(() => _errorText = null);

    if (_lessonId == null) {
      setState(() => _errorText = 'یک درس را انتخاب کنید.');
      return;
    }

    final start = _combine(_startTime);
    final end = _combine(_endTime);

    try {
      Validators.validateTimeRange(start, end);
    } on ValidationException catch (e) {
      setState(() => _errorText = e.message);
      return;
    }

    setState(() => _saving = true);

    final notes = _notesController.text.trim();
    final error = await widget.viewModel.addManualReview(
      _lessonId!,
      start,
      end,
      notes: notes.isEmpty ? null : notes,
      countsAsReview: _countsAsReview,
    );

    if (!mounted) return;

    if (error != null) {
      setState(() {
        _saving = false;
        _errorText = error;
      });
    } else {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateLabel = faDate(_date);

    return AlertDialog(
      title: const Text('افزودن مرور دستی'),
      content: SizedBox(
        width: min(380, MediaQuery.sizeOf(context).width * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<int>(
              initialValue: _lessonId,
              decoration: const InputDecoration(labelText: 'درس'),
              items: widget.lessons
                  .map(
                    (l) => DropdownMenuItem<int>(
                      value: l.lessonId,
                      child: Text(l.name),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => _lessonId = value),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today, size: 16),
              label: Text('تاریخ: $dateLabel'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickTime(isStart: true),
                    icon: const Icon(Icons.schedule, size: 16),
                    label: Text(
                      'شروع: ${faTime(_combine(_startTime))}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickTime(isStart: false),
                    icon: const Icon(Icons.schedule, size: 16),
                    label: Text(
                      'پایان: ${faTime(_combine(_endTime))}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'شروع و پایان هر مرور باید در یک روز باشد.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notesController,
              decoration: const InputDecoration(
                labelText: 'عنوان یا یادداشت (اختیاری)',
              ),
              maxLines: 2,
            ),
            // Manual entries used to be hardcoded to countsAsReview: false, so
            // a session logged after the fact could never enter the review
            // plan - the one thing the plan is for.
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
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorText!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('ذخیره'),
        ),
      ],
    );
  }
}
