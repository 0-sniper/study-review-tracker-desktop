import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/formatting/fa_format.dart';
import '../services/session_goal_preference_service.dart';

/// Asks for the target duration of a study session.
///
/// Presets cover the common focus blocks; the custom field accepts both
/// Persian and Latin digits. Returns whole minutes, or null on cancel.
Future<int?> showSessionGoalDialog(
  BuildContext context, {
  required int initialMinutes,
}) {
  return showDialog<int>(
    context: context,
    builder: (context) => SessionGoalDialog(initialMinutes: initialMinutes),
  );
}

class SessionGoalDialog extends StatefulWidget {
  const SessionGoalDialog({super.key, required this.initialMinutes});

  final int initialMinutes;

  @override
  State<SessionGoalDialog> createState() => _SessionGoalDialogState();
}

class _SessionGoalDialogState extends State<SessionGoalDialog> {
  static const _presets = [15, 25, 50];

  final _customController = TextEditingController();
  final _customFocus = FocusNode();
  int? _selectedPreset;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialMinutes.clamp(
      SessionGoalPreferenceService.minimumMinutes,
      SessionGoalPreferenceService.maximumMinutes,
    );
    if (_presets.contains(initial)) {
      _selectedPreset = initial;
    } else {
      // An existing custom value opens the dialog in the custom branch
      // instead of silently snapping to a preset the user never picked.
      _customController.text = faNum(initial);
    }
  }

  @override
  void dispose() {
    _customController.dispose();
    _customFocus.dispose();
    super.dispose();
  }

  bool get _customSelected => _selectedPreset == null;

  int? _customMinutes() {
    return int.tryParse(toWesternDigits(_customController.text.trim()));
  }

  void _submit() {
    final minutes = _selectedPreset ?? _customMinutes();
    if (minutes == null ||
        minutes < SessionGoalPreferenceService.minimumMinutes ||
        minutes > SessionGoalPreferenceService.maximumMinutes) {
      setState(() {
        _error =
            'مقدار هدف باید بین '
            '${faNum(SessionGoalPreferenceService.minimumMinutes)} و '
            '${faNum(SessionGoalPreferenceService.maximumMinutes)} دقیقه باشد.';
      });
      return;
    }
    Navigator.of(context).pop(minutes);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: const Text('هدف این جلسه'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'برای این جلسه یک مدت هدف انتخاب کنید. رسیدن به هدف، جلسه را '
                'خودکار تمام نمی‌کند؛ پایان دادن با شماست.',
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final minutes in _presets)
                    ChoiceChip(
                      label: Text(faMinutes(minutes * 60)),
                      selected: _selectedPreset == minutes,
                      onSelected: (_) => setState(() {
                        _selectedPreset = minutes;
                        _error = null;
                      }),
                    ),
                  ChoiceChip(
                    label: const Text('دلخواه'),
                    selected: _customSelected,
                    onSelected: (_) {
                      setState(() {
                        _selectedPreset = null;
                        _error = null;
                      });
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _customFocus.requestFocus();
                      });
                    },
                  ),
                ],
              ),
              if (_customSelected) ...[
                const SizedBox(height: 14),
                TextField(
                  key: const ValueKey('session_goal_custom_field'),
                  controller: _customController,
                  focusNode: _customFocus,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹]')),
                  ],
                  onSubmitted: (_) => _submit(),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: 'مدت دلخواه (دقیقه)',
                    helperText:
                        '${faNum(SessionGoalPreferenceService.minimumMinutes)} تا '
                        '${faNum(SessionGoalPreferenceService.maximumMinutes)} دقیقه',
                    errorText: _error,
                    errorMaxLines: 2,
                  ),
                ),
              ] else if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: TextStyle(color: colors.error)),
              ],
              const SizedBox(height: 10),
              Text(
                'هدف انتخاب‌شده برای جلسه‌های بعد هم استفاده می‌شود.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('انصراف'),
        ),
        FilledButton(onPressed: _submit, child: const Text('ثبت هدف')),
      ],
    );
  }
}
