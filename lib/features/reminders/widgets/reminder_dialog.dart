import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../shared/data/exceptions.dart';
import '../services/reminder_service.dart';

/// `۰۸:۳۰` from hour/minute fields, without bidi wrapping so it can prefill a
/// text field. Menus and snackbars wrap it in [ltr] when they need that.
String reminderClockLabel(int hour, int minute) => toPersianDigits(
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
    );

/// Opens the daily reminder editor. [onSave] is awaited inside the dialog so
/// a scheduling/persistence failure stays visible there with the user's input
/// intact; the dialog only closes after the service succeeds.
Future<ReminderSettings?> showReminderDialog(
  BuildContext context, {
  required ReminderSettings initial,
  required Future<void> Function(ReminderSettings settings) onSave,
}) {
  return showDialog<ReminderSettings>(
    context: context,
    builder: (_) => ReminderDialog(initial: initial, onSave: onSave),
  );
}

class ReminderDialog extends StatefulWidget {
  const ReminderDialog({
    super.key,
    required this.initial,
    required this.onSave,
  });

  final ReminderSettings initial;
  final Future<void> Function(ReminderSettings settings) onSave;

  @override
  State<ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<ReminderDialog> {
  late bool _enabled;
  late final TextEditingController _timeController;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initial.enabled;
    _timeController = TextEditingController(
      text: reminderClockLabel(widget.initial.hour, widget.initial.minute),
    );
  }

  @override
  void dispose() {
    _timeController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final parsed = parseFaClock(_timeController.text);
    final int hour;
    final int minute;
    if (parsed != null) {
      hour = parsed.$1;
      minute = parsed.$2;
    } else if (_enabled) {
      setState(() {
        _error = 'ساعت را به شکل ۲۴ ساعته و مانند ۲۰:۳۰ وارد کنید.';
      });
      return;
    } else {
      // Turning the reminder off does not need a readable time box. Keep the
      // last saved time instead of blocking the off switch on a typo.
      hour = widget.initial.hour;
      minute = widget.initial.minute;
    }
    final settings = ReminderSettings(
      enabled: _enabled,
      hour: hour,
      minute: minute,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(settings);
      if (!mounted) return;
      Navigator.of(context).pop(settings);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ValidationException
            ? error.message
            : 'ثبت یادآوری روزانه ناموفق بود: $error';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('یادآوری روزانه'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'در ساعت انتخاب‌شده یک اعلان روزانه یادآوری می‌کند که برنامهٔ '
              'مرور و درس‌های امروزت را ببینی. برنامه باید دست‌کم هر ۳۰ روز '
              'یک‌بار باز شود تا زمان‌بندی ادامه پیدا کند.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _enabled,
              onChanged:
                  _saving ? null : (value) => setState(() => _enabled = value),
              title: const Text('یادآوری روزانه فعال باشد'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _timeController,
              enabled: !_saving,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.datetime,
              decoration: const InputDecoration(
                labelText: 'ساعت یادآوری',
                hintText: '۲۰:۳۰',
                helperText: 'به شکل ۲۴ ساعته؛ ارقام فارسی هم پذیرفته می‌شوند.',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('ذخیره'),
        ),
      ],
    );
  }
}
