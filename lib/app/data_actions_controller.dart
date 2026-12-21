import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../core/logging/app_logger.dart';
import '../shared/data/exceptions.dart';
import '../features/review/data/review_repository.dart';
import '../shared/models/lesson.dart';
import '../shared/models/review_session.dart';
import '../features/data_management/services/backup_service.dart';
import '../features/data_management/services/export_service.dart';
import '../features/data_management/services/import_service.dart';
import './app_view_model.dart';

/// Import and export actions.
///
/// Lifted out of `home_screen.dart`, which was 1,015 lines of screen plus
/// overlay IPC plus these actions plus two duplicated menu builders.
class DataActionsController {
  DataActionsController({
    required this.viewModel,
    required this.reviewRepository,
    required this.onMessage,
  });

  final AppViewModel viewModel;
  final ReviewRepository reviewRepository;

  /// Shows a Persian, user-presentable message (a snackbar in the app).
  final void Function(String message) onMessage;

  final ExportService _exportService = const ExportService();
  final BackupService _backupService = const BackupService();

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
      // ValidationException already carries a user-ready Persian sentence
      // (an unreadable encoding, an unknown header row); anything else is a
      // genuine failure worth naming.
      onMessage(
        e is ValidationException ? e.message : 'ورود فایل ناموفق بود: $e',
      );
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
        build: (sessions, lessons) =>
            _exportService.exportCsv(sessions, lessons: lessons),
        successMessage: 'خروجی CSV ذخیره شد.',
        logLabel: 'CSV export',
      );

  Future<void> exportExcel() => _export(
        build: (sessions, lessons) => _exportService.exportExcel(sessions),
        successMessage: 'خروجی Excel ذخیره شد.',
        logLabel: 'Excel export',
      );

  /// Full-fidelity backup to a user-chosen JSON file: the only copy that
  /// survives a lost database, and a device-migration path.
  Future<void> exportBackup() async {
    late final List<ReviewSession> sessions;
    try {
      sessions = await reviewRepository.getAll();
    } catch (e) {
      AppLogger.instance
          .warning('Backup export failed reading sessions', error: e);
      onMessage('خواندن سابقه برای پشتیبان ناموفق بود: $e');
      return;
    }
    // Archiving hides a lesson from the active list but keeps its sessions in
    // statistics, history and the exports. Backing up only [viewModel.lessons]
    // wrote those sessions with a null `lessonSyncId`, and restoring that file
    // dropped every one of them - the history archiving promised to keep.
    late final List<Lesson> lessons;
    try {
      lessons = await viewModel.lessonRepository.getAll(includeArchived: true);
    } catch (e) {
      AppLogger.instance
          .warning('Backup export failed reading lessons', error: e);
      onMessage('خواندن درس‌ها برای پشتیبان ناموفق بود: $e');
      return;
    }
    if (lessons.isEmpty && sessions.isEmpty) {
      onMessage('هنوز داده‌ای برای پشتیبان‌گیری ثبت نشده است.');
      return;
    }
    try {
      final saved = await _backupService.exportBackupFile(
        lessons: lessons,
        sessions: sessions,
        lessonSyncIdByLessonId: {
          for (final Lesson lesson in lessons)
            if (lesson.lessonId != null && lesson.syncId != null)
              lesson.lessonId!: lesson.syncId!,
        },
      );
      if (saved) onMessage('فایل پشتیبان ذخیره شد.');
    } catch (e) {
      AppLogger.instance.warning('Backup export failed', error: e);
      onMessage('ساخت پشتیبان ناموفق بود: $e');
    }
  }

  /// Restores a JSON backup file: pick, preview counts, confirm, merge.
  /// Merge is by sync id with newer `updated_at` winning, so importing twice
  /// or importing your own export is safe.
  Future<void> importBackup(BuildContext context) async {
    final XFile file;
    try {
      final picked = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'پشتیبان JSON', extensions: ['json']),
        ],
      );
      if (picked == null) return; // user cancelled
      file = picked;
    } catch (e) {
      onMessage('انتخاب فایل ناموفق بود: $e');
      return;
    }
    final BackupContents contents;
    try {
      contents = await _backupService.decodeBackupText(
        await file.readAsString(),
      );
    } catch (e) {
      AppLogger.instance.warning('Backup decode failed', error: e);
      onMessage(
        e is ValidationException ? e.message : 'خواندن پشتیبان ناموفق بود: $e',
      );
      return;
    }
    final BackupApplyResult preview;
    try {
      preview = await _backupService.previewBackup(
        reviewRepository.db,
        contents,
      );
    } catch (e) {
      AppLogger.instance.warning('Backup preview failed', error: e);
      onMessage('بررسی پشتیبان ناموفق بود: $e');
      return;
    }
    if (!context.mounted) return;
    final confirmed = await _askBackupConfirm(context, preview);
    if (confirmed != true || !context.mounted) return;
    final BackupApplyResult result;
    try {
      result = await _backupService.applyBackup(
        reviewRepository.db,
        contents,
      );
    } catch (e) {
      AppLogger.instance.warning('Backup import failed', error: e);
      onMessage('بازیابی پشتیبان ناموفق بود: $e');
      return;
    }
    // The merge is already committed, so a failing reload is not a failed
    // restore: reporting one told the user to restore the same file again.
    try {
      await viewModel.refresh();
    } catch (e) {
      AppLogger.instance.warning('Reload after backup import failed', error: e);
    }
    onMessage(summarizeBackup(result));
  }

  Future<bool?> _askBackupConfirm(
    BuildContext context,
    BackupApplyResult preview,
  ) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('بازیابی پشتیبان'),
        content: Text(summarizeBackup(preview, preview: true)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('بازیابی'),
          ),
        ],
      ),
    );
  }

  String summarizeBackup(BackupApplyResult result, {bool preview = false}) {
    if (result.isEmpty && result.skipped == 0) {
      return 'پشتیبان با داده‌های فعلی یکسان است؛ چیزی تغییر نکرد.';
    }
    final verb = preview ? 'خواهد شد' : 'شد';
    final parts = <String>[
      '${faNum(result.lessonsAdded)} درس افزوده $verb',
      '${faNum(result.lessonsUpdated)} درس به‌روز $verb',
      '${faNum(result.sessionsAdded)} مرور افزوده $verb',
      '${faNum(result.sessionsUpdated)} مرور به‌روز $verb',
    ];
    if (result.skipped > 0) {
      parts.add('${faNum(result.skipped)} ردیف نادیده گرفته $verb');
      final labels = result.issueLabels;
      const maxListed = 5;
      parts.addAll(labels.take(maxListed));
      if (labels.length > maxListed) {
        parts.add('و ${faNum(labels.length - maxListed)} ردیف نامعتبر دیگر');
      }
    }
    return faInlineJoin(parts);
  }

  Future<void> _export({
    required Future<bool> Function(
      List<ReviewSession> sessions,
      List<Lesson> lessons,
    ) build,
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
    // Archived lessons keep their sessions in the export, so the CSV asks for
    // them too - otherwise their rows lost their category and archived flag.
    late final List<Lesson> lessons;
    try {
      lessons = await viewModel.lessonRepository.getAll(includeArchived: true);
    } catch (e) {
      AppLogger.instance.warning('$logLabel failed reading lessons', error: e);
      onMessage('خواندن درس‌ها برای خروجی ناموفق بود: $e');
      return;
    }
    try {
      final saved = await build(sessions, lessons);
      if (saved) onMessage(successMessage);
    } catch (e) {
      AppLogger.instance.warning('$logLabel failed', error: e);
      onMessage('ساخت خروجی ناموفق بود: $e');
    }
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
      final labels = result.invalidRowLabels;
      const maxListed = 5;
      parts.addAll(labels.take(maxListed));
      if (labels.length > maxListed) {
        parts.add('و ${faNum(labels.length - maxListed)} ردیف نامعتبر دیگر');
      }
    }
    return faInlineJoin(parts);
  }
}
