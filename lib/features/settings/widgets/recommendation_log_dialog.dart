import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../shared/data/exceptions.dart';
import '../../statistics/models/recommendation_acceptance.dart';
import '../../statistics/services/recommendation_event_service.dart';

/// One Persian line reporting acceptance against shown exposures, without any
/// causal claim. Latin digits never reach it.
String recommendationAcceptanceLabel(RecommendationAcceptance acceptance) {
  if (acceptance.shown == 0) {
    return 'هنوز پیشنهادی نمایش داده نشده است.';
  }
  return 'در ${faNum(RecommendationEventService.retentionDays)} روز گذشته: '
      '${faNum(acceptance.shown)} نمایش، '
      '${faNum(acceptance.started)} شروع، '
      '${faNum(acceptance.completed)} اتمام، '
      '${faNum(acceptance.dismissed)} رد شده.';
}

/// Opens the local recommendation-log settings. [onSave] is awaited inside the
/// dialog so a persistence failure stays visible with the switch intact; the
/// dialog closes only after the save succeeds.
Future<bool?> showRecommendationLogDialog(
  BuildContext context, {
  required bool initialEnabled,
  required RecommendationAcceptance acceptance,
  required Future<void> Function(bool enabled) onSave,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => RecommendationLogDialog(
      initialEnabled: initialEnabled,
      acceptance: acceptance,
      onSave: onSave,
    ),
  );
}

class RecommendationLogDialog extends StatefulWidget {
  const RecommendationLogDialog({
    super.key,
    required this.initialEnabled,
    required this.acceptance,
    required this.onSave,
  });

  final bool initialEnabled;
  final RecommendationAcceptance acceptance;
  final Future<void> Function(bool enabled) onSave;

  @override
  State<RecommendationLogDialog> createState() =>
      _RecommendationLogDialogState();
}

class _RecommendationLogDialogState extends State<RecommendationLogDialog> {
  late bool _enabled;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initialEnabled;
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_enabled);
      if (!mounted) return;
      Navigator.of(context).pop(_enabled);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ValidationException
            ? error.message
            : 'ثبت تنظیم پیشنهادها ناموفق بود: $error';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('ثبت پیشنهادها'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'رویدادهای پیشنهاد هوشمند (نمایش، شروع، اتمام و رد کردن) فقط '
              'روی همین دستگاه ذخیره می‌شوند. این رکوردها نام درس یا یادداشت '
              'ندارند، با همگام‌سازی یا پشتیبان فرستاده نمی‌شوند و پس از '
              '${faNum(RecommendationEventService.retentionDays)} روز پاک '
              'می‌شوند. رد کردن یک پیشنهاد در روزهای اخیر، رتبهٔ آن درس را '
              'کمی پایین می‌آورد؛ با خاموش کردن این ثبت، رتبه‌بندی دیگر از '
              'این رکوردها استفاده نمی‌کند.',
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
              title: const Text('ثبت پیشنهادها فعال باشد'),
            ),
            const SizedBox(height: 8),
            Text(
              recommendationAcceptanceLabel(widget.acceptance),
              style: theme.textTheme.bodySmall,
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
