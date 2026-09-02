import 'dart:math' show min;

import 'package:flutter/material.dart';

import '../data/exceptions.dart';
import '../models/lesson.dart';
import '../services/validators.dart';
import '../view_models/app_view_model.dart';

/// Shows the add/edit lesson dialog. Returns true if a lesson was
/// created/updated, false/null if cancelled.
Future<bool?> showLessonDialog(
  BuildContext context, {
  required AppViewModel viewModel,
  Lesson? lesson,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => _LessonDialog(viewModel: viewModel, lesson: lesson),
  );
}

class _LessonDialog extends StatefulWidget {
  const _LessonDialog({required this.viewModel, this.lesson});

  final AppViewModel viewModel;
  final Lesson? lesson;

  @override
  State<_LessonDialog> createState() => _LessonDialogState();
}

class _LessonDialogState extends State<_LessonDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _categoryController;
  late final TextEditingController _descriptionController;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.lesson?.name ?? '');
    _categoryController = TextEditingController(
      text: widget.lesson?.category ?? '',
    );
    _descriptionController = TextEditingController(
      text: widget.lesson?.description ?? '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _categoryController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _errorText = null);

    final String name;
    try {
      name = Validators.validateLessonName(_nameController.text);
    } on ValidationException catch (e) {
      setState(() => _errorText = e.message);
      return;
    }

    setState(() => _saving = true);

    final category = _categoryController.text.trim();
    final description = _descriptionController.text.trim();

    final String? error;
    if (widget.lesson == null) {
      error = await widget.viewModel.addLesson(
        name,
        category.isEmpty ? null : category,
        description.isEmpty ? null : description,
      );
    } else {
      error = await widget.viewModel.updateLesson(
        widget.lesson!.lessonId!,
        name,
        category.isEmpty ? null : category,
        description.isEmpty ? null : description,
      );
    }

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
    final isEditing = widget.lesson != null;
    return AlertDialog(
      title: Text(isEditing ? 'ویرایش درس' : 'افزودن درس'),
      content: SizedBox(
        width: min(380, MediaQuery.sizeOf(context).width * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameController,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.right,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'نام درس'),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _categoryController,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                labelText: 'دسته‌بندی (اختیاری)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descriptionController,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                labelText: 'توضیح (اختیاری)',
              ),
              maxLines: 3,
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
