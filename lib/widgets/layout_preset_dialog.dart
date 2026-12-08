part of 'registration_dialog.dart';

String _presetSummary(LayoutPreset preset) {
  final zone = BedZone.fromGeometry(preset.geometry);
  String format(double value) => _BedSettingsDialogState._metres(value);
  return '천장 ${format(preset.heightCm / 100)} m · '
      '침대 ${format(zone.bounds.width)} × ${format(zone.bounds.height)} m';
}

String _presetError(Object error) => switch (error) {
  StateError(:final message) => message,
  FormatException(:final message) => message,
  _ => '프리셋 설정을 저장하지 못했습니다. 다시 시도해 주세요.',
};

Future<bool> _confirmPreset(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

class _LayoutPresetsDialog extends StatefulWidget {
  const _LayoutPresetsDialog({required this.controller, required this.draft});

  final DashboardController controller;
  final LayoutPreset Function(String name) draft;

  @override
  State<_LayoutPresetsDialog> createState() => _LayoutPresetsDialogState();
}

class _LayoutPresetsDialogState extends State<_LayoutPresetsDialog> {
  bool _deleting = false;
  String? _error;

  Future<void> _delete(LayoutPreset preset) async {
    final confirmed = await _confirmPreset(
      context,
      title: '프리셋 삭제',
      message: '‘${preset.name}’을 삭제할까요? 적용된 호실의 설치나 배치는 바뀌지 않습니다.',
      action: '삭제',
    );
    if (!mounted || !confirmed) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await widget.controller.deleteLayoutPreset(preset.name);
    } catch (error) {
      if (mounted) setState(() => _error = _presetError(error));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _nameDraft() async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _SaveLayoutPresetDialog(
        controller: widget.controller,
        draft: widget.draft,
      ),
    );
    if (mounted && (saved ?? false)) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_deleting,
    child: AlertDialog(
      backgroundColor: AppColors.cardBg,
      title: const Text('설치·배치 프리셋'),
      content: SizedBox(
        width: 474,
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, child) {
            final presets = widget.controller.layoutPresets;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('천장 높이와 침대 배치를 함께 불러옵니다. 호실에는 자동 적용되지 않습니다.'),
                const SizedBox(height: 14),
                if (presets.isEmpty)
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.pageBg,
                      borderRadius: BorderRadius.all(Radius.circular(10)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '저장된 프리셋이 없습니다.',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          SizedBox(height: 4),
                          Text('‘현재 배치 저장’으로 다른 호실에 재사용할 설정을 만들어 보세요.'),
                        ],
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: presets.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final preset = presets[index];
                        return Material(
                          color: AppColors.pageBg,
                          borderRadius: BorderRadius.circular(10),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            leading: const Icon(
                              Icons.bed_outlined,
                              color: AppColors.floorBtnSelected,
                            ),
                            title: Text(
                              preset.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(_presetSummary(preset)),
                            enabled: !_deleting,
                            onTap: _deleting
                                ? null
                                : () => Navigator.pop(context, preset),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: _deleting
                                      ? null
                                      : () => Navigator.pop(context, preset),
                                  child: const Text('불러오기'),
                                ),
                                IconButton(
                                  tooltip: '${preset.name} 삭제',
                                  onPressed: _deleting
                                      ? null
                                      : () => _delete(preset),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                if (_error case final error?) ...[
                  const SizedBox(height: 10),
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: _deleting ? null : () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
        FilledButton.icon(
          onPressed: _deleting ? null : _nameDraft,
          icon: const Icon(Icons.save_outlined),
          label: const Text('현재 배치 저장'),
        ),
      ],
    ),
  );
}

class _SaveLayoutPresetDialog extends StatefulWidget {
  const _SaveLayoutPresetDialog({
    required this.controller,
    required this.draft,
  });

  final DashboardController controller;
  final LayoutPreset Function(String name) draft;

  @override
  State<_SaveLayoutPresetDialog> createState() =>
      _SaveLayoutPresetDialogState();
}

class _SaveLayoutPresetDialogState extends State<_SaveLayoutPresetDialog> {
  final _name = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _draftSummary() {
    try {
      final preset = widget.draft('현재 배치');
      final bedHeight = _BedSettingsDialogState._metres(
        preset.zone['bed_height']!,
      );
      return '${_presetSummary(preset)} · 침대 높이 $bedHeight m';
    } on FormatException {
      return null;
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    try {
      final preset = widget.draft(_name.text);
      if (widget.controller.layoutPresets.any((p) => p.name == preset.name)) {
        final overwrite = await _confirmPreset(
          context,
          title: '프리셋 덮어쓰기',
          message: '‘${preset.name}’이 이미 있습니다. 현재 천장 높이와 침대 배치로 바꿀까요?',
          action: '덮어쓰기',
        );
        if (!mounted || !overwrite) return;
      }
      setState(() {
        _saving = true;
        _error = null;
      });
      await widget.controller.saveLayoutPreset(preset);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = _presetError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      backgroundColor: AppColors.cardBg,
      title: const Text('프리셋 저장'),
      content: SizedBox(
        width: 392,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_draftSummary() ?? '유효한 설치 높이를 입력한 뒤 저장할 수 있습니다.'),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              autofocus: true,
              enabled: !_saving,
              maxLength: LayoutPreset.maxName,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '프리셋 이름',
                hintText: '예: 표준 1인실',
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
            ),
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? '저장 중…' : '저장'),
        ),
      ],
    ),
  );
}
