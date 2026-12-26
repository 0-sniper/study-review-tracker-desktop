import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/material.dart';

import '../../../core/config/app_config.dart';
import '../../../core/formatting/fa_format.dart';
import '../../../core/version/app_version.dart';
import '../models/app_release.dart';
import '../services/app_updater.dart';
import '../services/release_downloader.dart';
import '../services/update_applier.dart';
import '../services/update_service.dart';

/// `۱.۵.۳۱ (ساخت ۵۱)` for a version or release tag, with Persian digits.
///
/// The build number is shown only when the value states one, so
/// `v1.5.31-51-f341039` and `1.5.31+51` both read the same and a bare `1.5.32`
/// stays short. Text that is not a version is shown digit-converted, never
/// dropped.
String faVersionLabel(String raw) {
  final parsed = AppVersion.tryParse(raw);
  if (parsed == null) return toPersianDigits(raw.trim());
  final core = toPersianDigits(parsed.numbers.join('.'));
  final pre = parsed.preRelease;
  final build = parsed.build;
  final parts = <String>[
    core,
    if (pre != null && pre.isNotEmpty) '(${toPersianDigits(pre)})',
    if (build != null) '(ساخت ${faNum(build)})',
  ];
  return parts.join(' ');
}

/// Opens the in-app update dialog. The check runs once on open; the dialog
/// never contacts the network before the user chooses this menu entry.
Future<void> showUpdateDialog(BuildContext context, {AppUpdater? updater}) {
  final effective = updater ?? AppUpdater();
  return showDialog<void>(
    context: context,
    builder: (_) => UpdateDialog(updater: effective),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.updater});

  final AppUpdater updater;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

enum _UpdatePhase {
  checking,
  unavailable,
  upToDate,
  available,
  downloading,
  downloaded,
  downloadFailed,
  applying,
  applied,
  applyFailed,
}

class _UpdateDialogState extends State<UpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.checking;
  UpdateCheckResult? _result;
  AppReleaseAsset? _asset;
  double? _progress;
  int _received = 0;
  int? _total;
  File? _savedFile;
  String? _error;
  String? _openError;
  bool _oldCopyIntact = true;
  bool _restartScheduled = false;

  /// Bumped on every new check, download, cancel and dispose so a callback
  /// from an abandoned download cannot write into the current state.
  int _run = 0;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  void dispose() {
    _cancelled = true;
    _run++;
    super.dispose();
  }

  Future<void> _check() async {
    final run = ++_run;
    _cancelled = true;
    setState(() {
      _phase = _UpdatePhase.checking;
      _asset = null;
      _progress = null;
      _savedFile = null;
      _error = null;
      _openError = null;
      _oldCopyIntact = true;
      _restartScheduled = false;
    });
    final result = await widget.updater.check();
    if (!mounted || run != _run) return;
    setState(() {
      _result = result;
      _asset = result.release?.windowsZip;
      switch (result.availability) {
        case UpdateAvailability.updateAvailable:
          _phase = _UpdatePhase.available;
        case UpdateAvailability.upToDate:
          _phase = _UpdatePhase.upToDate;
        case UpdateAvailability.unavailable:
          _phase = _UpdatePhase.unavailable;
      }
    });
  }

  Future<void> _startDownload() async {
    final asset = _asset;
    if (asset == null) return;
    final run = ++_run;
    _cancelled = false;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _progress = null;
      _received = 0;
      _total = asset.size;
      _error = null;
      _openError = null;
    });
    try {
      final file = await widget.updater.download(
        asset,
        onProgress: (received, total) {
          if (!mounted || run != _run) return;
          setState(() {
            _received = received;
            if (total != null && total > 0) _total = total;
            final known = _total;
            _progress = known != null && known > 0
                ? (received / known).clamp(0.0, 1.0)
                : null;
          });
        },
        isCancelled: () => _cancelled || !mounted,
      );
      if (!mounted || run != _run) return;
      setState(() {
        _savedFile = file;
        _phase = _UpdatePhase.downloaded;
      });
    } on UpdateDownloadCancelled {
      // Cancel already moved the dialog back to the release view.
    } catch (error) {
      if (!mounted || run != _run) return;
      setState(() {
        _phase = _UpdatePhase.downloadFailed;
        _error = error is UpdateDownloadException
            ? error.message
            : 'دریافت نسخهٔ جدید ناموفق بود.';
      });
    }
  }

  Future<void> _startApply() async {
    final file = _savedFile;
    if (file == null) return;
    final run = ++_run;
    _cancelled = true;
    setState(() {
      _phase = _UpdatePhase.applying;
      _error = null;
      _openError = null;
      _oldCopyIntact = true;
    });
    try {
      final result = await widget.updater.applyUpdate(file);
      if (!mounted || run != _run) return;
      setState(() {
        _phase = _UpdatePhase.applied;
        _oldCopyIntact = true;
        _restartScheduled = result.deferred;
      });
      if (result.deferred) unawaited(_exitForHelper(widget.updater.exitApp));
    } catch (error) {
      if (!mounted || run != _run) return;
      setState(() {
        _phase = _UpdatePhase.applyFailed;
        _oldCopyIntact = error is! UpdateApplyException || error.oldCopyIntact;
        _error = error is UpdateApplyException
            ? error.message
            : 'نصب نسخهٔ جدید ناموفق بود.';
      });
    }
  }

  /// Lets the applied message show for a moment, then closes the app so the
  /// Windows helper can swap the folders and start the new build.
  ///
  /// This does not depend on the dialog staying open: closing it while the
  /// message is shown must not leave the helper waiting for a process that
  /// never exits.
  Future<void> _exitForHelper(Future<void> Function() exitApp) async {
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await exitApp();
  }

  void _cancelDownload() {
    _cancelled = true;
    _run++;
    setState(() {
      _phase = _UpdatePhase.available;
      _progress = null;
      _openError = null;
    });
  }

  Future<void> _openReleasePage() async {
    final uri = _result?.release?.pageUri ?? AppConfig.releasesPageUri;
    final opened = await widget.updater.openUrl(uri);
    if (!mounted) return;
    setState(() {
      _openError = opened ? null : 'باز کردن مرورگر ممکن نشد.';
    });
  }

  Future<void> _openDownloadFolder() async {
    final file = _savedFile;
    if (file == null) return;
    final opened = await widget.updater.openFolder(file.parent.path);
    if (!mounted) return;
    setState(() {
      _openError = opened ? null : 'باز کردن پوشه ممکن نشد.';
    });
  }

  double? get _progressFraction => _progress;

  String get _progressLabel {
    final total = _total;
    if (total != null && total > 0) {
      final percent = (_received / total * 100).clamp(0, 100).round();
      return 'دریافت شد: ${faPercent(percent)}';
    }
    final megabytes = _received / (1024 * 1024);
    return 'دریافت شد: ${faNum(megabytes, fractionDigits: 1)} مگابایت';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Semantics(
      namesRoute: true,
      label: 'به‌روزرسانی برنامه',
      child: AlertDialog(
        title: const Text('به‌روزرسانی برنامه'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ..._content(theme, muted),
              if (_openError != null) ...[
                const SizedBox(height: 10),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _openError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: _actions(),
      ),
    );
  }

  List<Widget> _content(ThemeData theme, TextStyle? muted) {
    switch (_phase) {
      case _UpdatePhase.checking:
        return [
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text('در حال بررسی به‌روزرسانی…', style: muted),
              ),
            ],
          ),
        ];
      case _UpdatePhase.unavailable:
        return [
          Text(
            'بررسی به‌روزرسانی ممکن نشد. اتصال اینترنت را بررسی کن و دوباره '
            'تلاش کن. اگر مخزن برنامه خصوصی باشد، صفحهٔ انتشار را در مرورگر '
            'باز کن.',
            style: theme.textTheme.bodyMedium,
          ),
        ];
      case _UpdatePhase.upToDate:
        return [
          Text(
            'برنامه به‌روز است. نسخهٔ نصب‌شده '
            '${faVersionLabel(AppConfig.installedVersion)} است.',
            style: theme.textTheme.bodyMedium,
          ),
        ];
      case _UpdatePhase.available:
        return _availableContent(theme, muted);
      case _UpdatePhase.downloading:
        return [
          Text(
            'در حال دریافت نسخهٔ جدید',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(value: _progressFraction),
          const SizedBox(height: 8),
          Text(_progressLabel, style: muted),
        ];
      case _UpdatePhase.downloaded:
        return _downloadedContent(theme, muted);
      case _UpdatePhase.downloadFailed:
        return [
          Text(
            'دریافت نسخهٔ جدید ناموفق بود: ${_error ?? 'خطای نامشخص'}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ];
      case _UpdatePhase.applying:
        return [
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text('در حال نصب نسخهٔ جدید…', style: muted),
              ),
            ],
          ),
        ];
      case _UpdatePhase.applied:
        return [
          Text(
            'نسخهٔ جدید نصب شد.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            _restartScheduled
                ? 'برنامه بسته می‌شود و نسخهٔ جدید باز می‌شود.'
                : 'برنامه را ببند و دوباره باز کن تا نسخهٔ جدید اجرا شود.',
            style: theme.textTheme.bodyMedium,
          ),
        ];
      case _UpdatePhase.applyFailed:
        return [
          Text(
            'نصب نسخهٔ جدید ناموفق بود: ${_error ?? 'خطای نامشخص'}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _oldCopyIntact
                ? 'نسخهٔ قبلی دست‌نخورده ماند.'
                : 'برای بازیابی نسخهٔ سالم، «تلاش دوباره» را بزن؛ اگر درست '
                    'نشد برنامه را دوباره نصب کن.',
            style: muted,
          ),
        ];
    }
  }

  List<Widget> _availableContent(ThemeData theme, TextStyle? muted) {
    final release = _result?.release;
    final notes = release?.notes.trim() ?? '';
    final asset = _asset;
    final size = asset?.size;
    return [
      Text(
        release == null
            ? 'نسخهٔ جدید در دسترس است.'
            : 'نسخهٔ ${faVersionLabel(release.tagName)} در دسترس است.',
        style:
            theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      Text(
        'نسخهٔ فعلی: ${faVersionLabel(AppConfig.installedVersion)}',
        style: muted,
      ),
      const SizedBox(height: 12),
      Text(
        'تغییرات این نسخه',
        style: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 6),
      if (notes.isEmpty)
        Text('یادداشتی برای این انتشار ثبت نشده است.', style: muted)
      else
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 180),
          child: SingleChildScrollView(
            child: SelectableText(
              notes,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ),
        ),
      if (widget.updater.canDownload && asset != null) ...[
        const SizedBox(height: 10),
        Text(
          size != null && size > 0
              ? 'حجم دریافت: '
                  '${faNum(size / (1024 * 1024), fractionDigits: 1)} مگابایت'
              : 'فایل نصبی این نسخه آمادهٔ دریافت است.',
          style: muted,
        ),
        const SizedBox(height: 4),
        Text(
          'فایل در پوشهٔ دانلودها ذخیره می‌شود و از همان‌جا نسخهٔ جدید نصب '
          'می‌شود.',
          style: muted,
        ),
      ],
    ];
  }

  List<Widget> _downloadedContent(ThemeData theme, TextStyle? muted) {
    final file = _savedFile;
    return [
      Text(
        'نسخهٔ جدید ذخیره شد.',
        style:
            theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: SelectableText(
          file?.path ?? '',
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
          style: theme.textTheme.bodySmall,
        ),
      ),
      const SizedBox(height: 10),
      Text(
        'برای نصب، دکمهٔ «نصب به‌روزرسانی» را بزن. برنامه خودش فایل‌های نسخهٔ '
        'جدید را جایگزین می‌کند و نسخهٔ قبلی را نگه می‌دارد تا اگر نصب نشد '
        'برگرداند.',
        style: muted,
      ),
    ];
  }

  List<Widget> _actions() {
    final close = TextButton(
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('بستن'),
    );
    switch (_phase) {
      case _UpdatePhase.checking:
        return [close];
      case _UpdatePhase.unavailable:
        return [
          close,
          TextButton(
            onPressed: _openReleasePage,
            child: const Text('صفحهٔ انتشار'),
          ),
          FilledButton(
            onPressed: _check,
            child: const Text('تلاش دوباره'),
          ),
        ];
      case _UpdatePhase.upToDate:
        return [close];
      case _UpdatePhase.available:
        final canDownload = widget.updater.canDownload && _asset != null;
        return [
          close,
          TextButton(
            onPressed: _openReleasePage,
            child: const Text('صفحهٔ انتشار'),
          ),
          if (canDownload)
            FilledButton(
              onPressed: _startDownload,
              child: const Text('دریافت نسخهٔ جدید'),
            ),
        ];
      case _UpdatePhase.downloading:
        return [
          TextButton(
            onPressed: _cancelDownload,
            child: const Text('لغو دریافت'),
          ),
        ];
      case _UpdatePhase.downloaded:
        return [
          close,
          TextButton(
            onPressed: _openDownloadFolder,
            child: const Text('باز کردن پوشه'),
          ),
          if (widget.updater.canApply)
            FilledButton(
              onPressed: _startApply,
              child: const Text('نصب به‌روزرسانی'),
            ),
        ];
      case _UpdatePhase.downloadFailed:
        return [
          close,
          TextButton(
            onPressed: _openReleasePage,
            child: const Text('صفحهٔ انتشار'),
          ),
          FilledButton(
            onPressed: _startDownload,
            child: const Text('تلاش دوباره'),
          ),
        ];
      case _UpdatePhase.applying:
        return const <Widget>[];
      case _UpdatePhase.applied:
        return [close];
      case _UpdatePhase.applyFailed:
        return [
          close,
          TextButton(
            onPressed: _openDownloadFolder,
            child: const Text('باز کردن پوشه'),
          ),
          FilledButton(
            onPressed: _startApply,
            child: const Text('تلاش دوباره'),
          ),
        ];
    }
  }
}
