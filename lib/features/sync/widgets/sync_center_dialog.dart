import 'package:flutter/material.dart';

import '../services/firestore_sync_service.dart';
import '../../../core/formatting/fa_format.dart';

class SyncCenterDialog extends StatefulWidget {
  const SyncCenterDialog({super.key, required this.service});

  final FirestoreSyncService service;

  @override
  State<SyncCenterDialog> createState() => _SyncCenterDialogState();
}

class _SyncCenterDialogState extends State<SyncCenterDialog> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _acceptedRemoteIds = <String>{};
  SyncPreview? _preview;
  bool _registerMode = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _authenticate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = _registerMode
        ? await widget.service.register(
            _emailController.text,
            _passwordController.text,
          )
        : await widget.service.signIn(
            _emailController.text,
            _passwordController.text,
          );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = result;
    });
  }

  Future<void> _prepare() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preview = await widget.service.prepare();
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _acceptedRemoteIds
          ..clear()
          ..addAll(
            preview.changes
                .where(
                  (change) =>
                      change.direction == SyncDirection.receive &&
                      !change.requiresExplicitApproval,
                )
                .map((change) => change.id),
          );
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = widget.service.syncErrorMessage(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    final preview = _preview;
    if (preview == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.service.apply(preview, _acceptedRemoteIds);
      if (!mounted) return;
      final message = StringBuffer(
        '${faNum(result.received)} تغییر دریافت و '
        '${faNum(result.uploaded)} تغییر ارسال شد.',
      );
      if (result.skipped > 0) {
        message.write(
          ' ${faNum(result.skipped)} مورد اعمال نشد؛ در همگام‌سازی بعدی دوباره بررسی می‌شود.',
        );
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message.toString())));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = widget.service.syncErrorMessage(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openRestore() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final backups = await widget.service.localBackups();
      if (!mounted) return;
      final selected = await showDialog<SyncBackup>(
        context: context,
        builder: (context) => _BackupPickerDialog(backups: backups),
      );
      if (selected == null || !mounted) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('بازگردانی پشتیبان'),
          content: Text(
            'درس‌ها و مرورهای فعلی با نسخهٔ ${faDate(selected.createdAt)} '
            '(${faNum(selected.lessonCount)} درس، '
            '${faNum(selected.reviewCount)} مرور) جایگزین می‌شوند. '
            'پیش از جایگزینی، از داده‌های فعلی یک نسخهٔ خودکار ساخته '
            'می‌شود و از همین فهرست قابل بازگردانی است.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('بازگردانی'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      await widget.service.restoreBackup(selected.backupId);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('پشتیبان بازگردانی شد.')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = widget.service.syncErrorMessage(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final signedIn = widget.service.isSignedIn;
    final preview = _preview;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.sync_alt_rounded, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          const Expanded(child: Text('بازبینی همگام‌سازی')),
          if (signedIn)
            IconButton(
              tooltip: 'خروج از حساب',
              onPressed: _busy
                  ? null
                  : () async {
                      await widget.service.signOut();
                      if (mounted) setState(() => _preview = null);
                    },
              icon: const Icon(Icons.logout_rounded),
            ),
        ],
      ),
      content: SizedBox(
        width: 620,
        child: !widget.service.isAvailable
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    FirestoreSyncService.unavailableMessage,
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'پشتیبان‌های محلی همین دستگاه در دسترس‌اند و از دکمهٔ '
                    '«بازگردانی پشتیبان» پایین همین پنجره بازگردانی می‌شوند.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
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
              )
            : !signedIn
                ? _loginView(theme)
                : preview == null
                    ? _prepareView(theme)
                    : _previewView(theme, preview),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('بستن'),
        ),
        // Local device backups, not cloud data: this works with no account,
        // which is why it must not sit behind the sign-in gate.
        TextButton.icon(
          onPressed: _busy ? null : _openRestore,
          icon: const Icon(Icons.restore_rounded),
          label: const Text('بازگردانی پشتیبان'),
        ),
        if (signedIn && preview == null)
          FilledButton.icon(
            onPressed: _busy ? null : _prepare,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.visibility_outlined),
            label: const Text('تهیهٔ پیش‌نمایش'),
          ),
        if (preview != null)
          FilledButton.icon(
            onPressed: _busy ? null : _apply,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_outline_rounded),
            label: const Text('تأیید و اعمال'),
          ),
      ],
    );
  }

  Widget _loginView(ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _registerMode
              ? 'حساب Firebase جدید بسازید'
              : 'برای همگام‌سازی وارد حساب Firebase شوید',
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'ایمیل',
            prefixIcon: Icon(Icons.email_outlined),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: true,
          onSubmitted: (_) => _busy ? null : _authenticate(),
          decoration: const InputDecoration(
            labelText: 'رمز عبور',
            prefixIcon: Icon(Icons.lock_outline_rounded),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() => _registerMode = !_registerMode),
          child: Text(
            _registerMode ? 'حساب دارم؛ ورود' : 'حساب ندارم؛ ثبت‌نام',
          ),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : _authenticate,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  _registerMode
                      ? Icons.person_add_alt_1_rounded
                      : Icons.login_rounded,
                ),
          label: Text(_registerMode ? 'ساخت حساب' : 'ورود'),
        ),
      ],
    );
  }

  Widget _prepareView(ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'واردشده با ${widget.service.user?.email ?? 'حساب Firebase'}',
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 12),
        const Text(
          'قبل از دریافت هر تغییری، یک پشتیبان کامل محلی در همین دستگاه ثبت می‌شود و از همین پنجره قابل بازگردانی است. سپس تغییرات دریافت‌شده و ارسال‌شده را می‌بینید و خودتان آن‌ها را تأیید می‌کنید.',
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ],
    );
  }

  Widget _previewView(ThemeData theme, SyncPreview preview) {
    if (preview.changes.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 22),
        child: Text('هیچ تغییری برای همگام‌سازی وجود ندارد.'),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.58),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Expanded(
                child: _SyncMetric(
                  icon: Icons.download_rounded,
                  label: 'دریافت',
                  value: preview.receivedCount,
                  color: theme.colorScheme.primary,
                ),
              ),
              Container(
                height: 34,
                width: 1,
                color: theme.colorScheme.onSecondaryContainer.withValues(
                  alpha: 0.16,
                ),
              ),
              Expanded(
                child: _SyncMetric(
                  icon: Icons.upload_rounded,
                  label: 'ارسال',
                  value: preview.uploadCount,
                  color: theme.colorScheme.tertiary,
                ),
              ),
            ],
          ),
        ),
        if (preview.conflictCount > 0) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer.withValues(alpha: 0.62),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: theme.colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${faNum(preview.conflictCount)} تعارض هم‌زمان یافت شد؛ این موردها به‌صورت پیش‌فرض انتخاب نشده‌اند.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          height: 300,
          child: ListView.separated(
            itemCount: preview.changes.length,
            separatorBuilder: (context, index) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final change = preview.changes[index];
              final receiving = change.direction == SyncDirection.receive;
              final accepted = _acceptedRemoteIds.contains(change.id);
              return CheckboxListTile(
                value: receiving ? accepted : true,
                onChanged: receiving
                    ? (value) => setState(() {
                          if (value == true) {
                            _acceptedRemoteIds.add(change.id);
                          } else {
                            _acceptedRemoteIds.remove(change.id);
                          }
                        })
                    : null,
                secondary: Icon(
                  change.requiresExplicitApproval
                      ? Icons.warning_amber_rounded
                      : receiving
                          ? Icons.download_rounded
                          : Icons.upload_rounded,
                  color: change.requiresExplicitApproval
                      ? theme.colorScheme.error
                      : receiving
                          ? theme.colorScheme.primary
                          : theme.colorScheme.tertiary,
                ),
                title: Text(change.title),
                subtitle: Text(
                  change.requiresExplicitApproval
                      ? '${change.summary}\nبرای اعمال، تیک این مورد را خودتان بزنید.'
                      : change.summary,
                ),
                controlAffinity: ListTileControlAffinity.trailing,
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'تغییرات دریافتی را کنترل کنید. تعارض‌های هم‌زمان فقط با تأیید صریح شما اعمال می‌شوند و پشتیبان محلی این مرحله حفظ می‌شود.',
          style: theme.textTheme.bodySmall,
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ],
    );
  }
}

class _BackupPickerDialog extends StatelessWidget {
  const _BackupPickerDialog({required this.backups});

  final List<SyncBackup> backups;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('انتخاب پشتیبان محلی'),
      content: SizedBox(
        width: 520,
        child: backups.isEmpty
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('هنوز پشتیبانی ثبت نشده است.'),
              )
            : SizedBox(
                height: 320,
                child: ListView.separated(
                  itemCount: backups.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final backup = backups[index];
                    return ListTile(
                      leading: Icon(
                        Icons.inventory_2_outlined,
                        color: theme.colorScheme.primary,
                      ),
                      title: Text(
                        '${faDate(backup.createdAt)}، ${faTime(backup.createdAt)}',
                      ),
                      subtitle: Text(
                        '${faNum(backup.lessonCount)} درس، '
                        '${faNum(backup.reviewCount)} مرور'
                        '${backup.state == 'pre-restore' ? ' (نسخهٔ خودکار پیش از بازگردانی)' : ''}',
                      ),
                      onTap: () => Navigator.of(context).pop(backup),
                    );
                  },
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('انصراف'),
        ),
      ],
    );
  }
}

class _SyncMetric extends StatelessWidget {
  const _SyncMetric({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  final IconData icon;
  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(height: 3),
        Text(
          faNum(value),
          textDirection: TextDirection.ltr,
          style: theme.textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(label, style: theme.textTheme.labelSmall),
      ],
    );
  }
}
