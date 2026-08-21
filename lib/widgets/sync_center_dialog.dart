import 'package:flutter/material.dart';

import '../services/firestore_sync_service.dart';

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
        ? await widget.service
            .register(_emailController.text, _passwordController.text)
        : await widget.service
            .signIn(_emailController.text, _passwordController.text);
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
                .where((change) => change.direction == SyncDirection.receive)
                .map((change) => change.id),
          );
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'آماده‌سازی همگام‌سازی انجام نشد: $e');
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                '${result.received} تغییر دریافت و ${result.uploaded} تغییر ارسال شد.')),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'آماده‌سازی همگام‌سازی انجام نشد: $e');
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
        child: !signedIn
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
        if (signedIn && preview == null)
          FilledButton.icon(
            onPressed: _busy ? null : _prepare,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.visibility_outlined),
            label: const Text('تهیهٔ پیش‌نمایش'),
          ),
        if (preview != null)
          FilledButton.icon(
            onPressed: _busy ? null : _apply,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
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
              labelText: 'ایمیل', prefixIcon: Icon(Icons.email_outlined)),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: true,
          onSubmitted: (_) => _busy ? null : _authenticate(),
          decoration: const InputDecoration(
              labelText: 'رمز عبور',
              prefixIcon: Icon(Icons.lock_outline_rounded)),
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
          child:
              Text(_registerMode ? 'حساب دارم؛ ورود' : 'حساب ندارم؛ ثبت‌نام'),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : _authenticate,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(_registerMode
                  ? Icons.person_add_alt_1_rounded
                  : Icons.login_rounded),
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
        Text('واردشده با ${widget.service.user?.email ?? 'حساب Firebase'}',
            style: theme.textTheme.bodyLarge),
        const SizedBox(height: 12),
        const Text(
          'قبل از دریافت هر تغییری، یک پشتیبان کامل محلی در همین دستگاه ثبت می‌شود. سپس تغییرات دریافت‌شده و ارسال‌شده را می‌بینید و خودتان آن‌ها را تأیید می‌کنید.',
        ),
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
        Text(
          '${preview.receivedCount} دریافت · ${preview.uploadCount} ارسال',
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 10),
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
                  receiving ? Icons.download_rounded : Icons.upload_rounded,
                  color: receiving
                      ? theme.colorScheme.primary
                      : theme.colorScheme.tertiary,
                ),
                title: Text(change.title),
                subtitle: Text(change.summary),
                controlAffinity: ListTileControlAffinity.trailing,
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'تیک هر مورد دریافتی را بردارید تا در این مرحله به دستگاه اعمال نشود. پشتیبان محلی این مرحله حفظ می‌شود.',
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
