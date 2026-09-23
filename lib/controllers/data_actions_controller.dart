import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/formatting/fa_format.dart';
import '../core/logging/app_logger.dart';
import '../data/review_repository.dart';
import '../models/review_session.dart';
import '../services/auto_import_service.dart';
import '../services/export_service.dart';
import '../services/import_service.dart';
import '../view_models/app_view_model.dart';

/// Import, export, and the Android auto-sync check.
///
/// Lifted out of `home_screen.dart`, which was 1,015 lines of screen plus
/// overlay IPC plus these actions plus two duplicated menu builders.
class DataActionsController {
  DataActionsController({
    required this.viewModel,
    required this.reviewRepository,
    required this.autoImportService,
    required this.onMessage,
  });

  final AppViewModel viewModel;
  final ReviewRepository reviewRepository;
  final AutoImportService autoImportService;

  /// Shows a Persian, user-presentable message (a snackbar in the app).
  final void Function(String message) onMessage;

  final ExportService _exportService = const ExportService();
  bool _autoImportInFlight = false;

  /// Asks whether imported sessions should enter the review plan, then runs the
  /// import. Returns silently if the user cancels either step.
  Future<void> importCsv(BuildContext context) async {
    final countsAsReview = await _askImportOptions(context);
    if (countsAsReview == null) return;

    try {
      final result = await viewModel.importCsv(countsAsReview: countsAsReview);
      if (result == null) return; // user cancelled the file picker
      onMessage(summarizeImport(result));
    } catch (e) {
      AppLogger.instance.warning('CSV import failed', error: e);
      onMessage('ورود فایل ناموفق بود: $e');
    }
  }

  Future<bool?> _askImportOptions(BuildContext context) {
    var countsAsReview = false;
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('ورود CSV'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'درس‌ها و مرورهای فایل به داده‌های شما افزوده می‌شوند. '
                  'درس‌های هم‌نام ادغام می‌شوند و مرورهای تکراری به‌طور خودکار '
                  'نادیده گرفته می‌شوند؛ بنابراین ورود یک فایل برای بار دوم '
                  'امن است.',
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: countsAsReview,
                  onChanged: (value) =>
                      setDialogState(() => countsAsReview = value),
                  title: const Text('جلسات واردشده در صف مرور محاسبه شوند'),
                  subtitle: const Text(
                    'برای سابقهٔ مطالعه‌ای که می‌خواهید برنامهٔ مرور از آن '
                    'ساخته شود.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(countsAsReview),
              child: const Text('انتخاب فایل'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> exportCsv() => _export(
        build: _exportService.exportCsv,
        successMessage: 'خروجی CSV ذخیره شد.',
        logLabel: 'CSV export',
      );

  Future<void> exportExcel() => _export(
        build: _exportService.exportExcel,
        successMessage: 'خروجی Excel ذخیره شد.',
        logLabel: 'Excel export',
      );

  Future<void> _export({
    required Future<bool> Function(List<ReviewSession> sessions) build,
    required String successMessage,
    required String logLabel,
  }) async {
    // The DB read used to sit outside the try: a locked or corrupt database
    // escaped into fire-and-forget menu callers as an unhandled zone error
    // with no snackbar. Everything user-visible is guarded now.
    late final List<ReviewSession> sessions;
    try {
      sessions = await reviewRepository.getAll();
    } catch (e) {
      AppLogger.instance.warning('$logLabel failed reading sessions', error: e);
      onMessage('خواندن سابقه برای خروجی ناموفق بود: $e');
      return;
    }
    if (sessions.isEmpty) {
      onMessage('هنوز سابقه‌ای از مرور ثبت نشده است.');
      return;
    }
    try {
      final saved = await build(sessions);
      if (saved) onMessage(successMessage);
    } catch (e) {
      AppLogger.instance.warning('$logLabel failed', error: e);
      onMessage('ساخت خروجی ناموفق بود: $e');
    }
  }

  /// Silent check for a newer backup file in the Syncthing folder. Called on
  /// startup and app resume - never shows an error, since the user did not ask
  /// for anything just by opening the app. [announceIfIdle] only matters for
  /// the explicit "enable auto-sync" action, so the user gets some confirmation
  /// even when there is nothing new yet.
  Future<void> checkAutoImport({bool announceIfIdle = false}) async {
    if (!Platform.isAndroid) return;
    // Startup and app-resume can both trigger this; without a guard the same
    // file can be imported twice before markImported records it.
    if (_autoImportInFlight) return;
    if (!await Permission.manageExternalStorage.isGranted) return;

    _autoImportInFlight = true;
    try {
      final file = await autoImportService.findNewBackupFile();
      if (file == null) {
        if (announceIfIdle) onMessage('اطلاعات همگام‌سازی به‌روز است.');
        return;
      }
      final content = await file.readAsString();
      final result = await viewModel.importCsvContent(content);
      await autoImportService.markImported(file);
      onMessage('همگام‌سازی خودکار انجام شد: ${summarizeImport(result)}');
    } catch (e) {
      if (announceIfIdle) onMessage('بررسی همگام‌سازی خودکار ناموفق بود: $e');
      AppLogger.instance.warning('Auto-import check failed', error: e);
    } finally {
      _autoImportInFlight = false;
    }
  }

  /// One-time setup: requests the storage permission auto-sync needs, then runs
  /// an immediate check so the user sees it work right away.
  Future<void> enableAutoSync() async {
    final status = await Permission.manageExternalStorage.request();
    if (!status.isGranted) {
      onMessage(
        'برای همگام‌سازی خودکار به مجوز فضای ذخیره‌سازی نیاز است. می‌توانید '
        'بعداً آن را از تنظیمات سیستم فعال کنید.',
      );
      return;
    }
    await checkAutoImport(announceIfIdle: true);
  }

  String summarizeImport(ImportResult result) {
    final parts = <String>[
      '${faNum(result.sessionsImported)} مرور وارد شد',
      '${faNum(result.totalLessonsTouched)} درس '
          '(${faNum(result.lessonsCreated)} جدید، '
          '${faNum(result.lessonsMatched)} ادغام‌شده)',
    ];
    if (result.sessionsSkippedDuplicate > 0) {
      parts.add(
        '${faNum(result.sessionsSkippedDuplicate)} مرور تکراری نادیده گرفته شد',
      );
    }
    if (result.rowsSkippedInvalid > 0) {
      parts.add(
        '${faNum(result.rowsSkippedInvalid)} ردیف نامعتبر نادیده گرفته شد',
      );
    }
    return parts.join(' \u00b7 ');
  }
}
