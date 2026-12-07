import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class ManagementEditor extends StatefulWidget {
  const ManagementEditor({
    super.key,
    required this.title,
    required this.fields,
    required this.save,
    this.clearAssignment,
  });

  final String title;
  final List<Widget> fields;
  final Future<void> Function() save;
  final Future<void> Function()? clearAssignment;

  @override
  State<ManagementEditor> createState() => _ManagementEditorState();
}

class _ManagementEditorState extends State<ManagementEditor> {
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  Future<void> _save(Future<void> Function() operation) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await operation();
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is StateError
            ? error.message
            : '저장하지 못했습니다. 다시 시도해 주세요.';
        _saving = false;
      });
    }
  }

  Future<void> _clearAssignment() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('환자 배정 해제'),
        content: const Text('이 베드를 미배정 상태로 변경할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('배정 해제'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _save(widget.clearAssignment!);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        backgroundColor: AppColors.cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(widget.title),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 460,
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final field in widget.fields)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: field,
                    ),
                  if (_error != null)
                    Text(
                      _error!,
                      style: const TextStyle(color: AppColors.statusRed),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (widget.clearAssignment != null)
            TextButton(
              onPressed: _saving ? null : _clearAssignment,
              child: const Text('배정 해제'),
            ),
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: _saving
                ? null
                : () {
                    final form = _form.currentState!;
                    if (!form.validate()) return;
                    form.save();
                    _save(widget.save);
                  },
            child: Text(_saving ? '저장 중…' : '저장'),
          ),
        ],
      ),
    );
  }
}

class ManagementField extends StatelessWidget {
  const ManagementField({
    super.key,
    required this.label,
    required this.initial,
    required this.onSaved,
    this.validator,
    this.readOnly = false,
    this.maxLength = 120,
    this.lines = 1,
  });

  final String label;
  final String initial;
  final ValueChanged<String> onSaved;
  final String? Function(String)? validator;
  final bool readOnly;
  final int maxLength;
  final int lines;

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: initial,
    readOnly: readOnly,
    maxLength: maxLength,
    maxLines: lines,
    decoration: InputDecoration(
      labelText: label,
      counterText: '',
      border: const OutlineInputBorder(),
    ),
    validator: (value) => validator?.call(value?.trim() ?? ''),
    onSaved: (value) => onSaved(value?.trim() ?? ''),
  );
}
