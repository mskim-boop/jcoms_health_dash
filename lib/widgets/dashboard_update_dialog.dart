import 'package:flutter/material.dart';

import '../services/app_update.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';

/// Ask before replacing this dashboard with the hub's newer build, then
/// download it and restart into it.
Future<void> showDashboardUpdateDialog(
  BuildContext context,
  DashboardController controller,
) {
  final release = controller.dashboardUpdate;
  if (release == null) return Future.value();
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        DashboardUpdateDialog(controller: controller, release: release),
  );
}

class DashboardUpdateDialog extends StatefulWidget {
  const DashboardUpdateDialog({
    super.key,
    required this.controller,
    required this.release,
  });

  final DashboardController controller;
  final DashboardRelease release;

  @override
  State<DashboardUpdateDialog> createState() => _DashboardUpdateDialogState();
}

class _DashboardUpdateDialogState extends State<DashboardUpdateDialog> {
  bool _busy = false;
  int _received = 0;
  String? _error;

  Future<void> _install() async {
    setState(() {
      _busy = true;
      _error = null;
      _received = 0;
    });
    try {
      await widget.controller.installDashboardUpdate(
        progress: (received) {
          if (mounted) setState(() => _received = received);
        },
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is StateError ? error.message : '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final current = widget.controller.dashboardVersion ?? '알 수 없음';
    final mb = (release.size / (1 << 20)).toStringAsFixed(0);
    return AlertDialog(
      key: const ValueKey('dashboard-update-dialog'),
      title: const Row(
        children: [
          Icon(Icons.system_update_rounded, color: AppColors.floorBtnSelected),
          SizedBox(width: 10),
          Text('대시보드 업데이트'),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('지금 버전  $current'),
            Text(
              '새 버전  ${release.version}  ($mb MB)',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (release.uploaded != null)
              Text('허브에 올린 시각  ${release.uploaded}'),
            if (release.note != null) Text('내용  ${release.note}'),
            const SizedBox(height: 14),
            const Text(
              '업데이트를 받으면 대시보드가 잠시(약 1분) 닫혔다가 새 버전으로 다시 열립니다. '
              '그동안에도 허브는 측정과 경보 기록을 계속합니다. '
              '설치에 실패하면 지금 버전으로 다시 열립니다.',
            ),
            if (_busy) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: release.size == 0 ? null : _received / release.size,
              ),
              const SizedBox(height: 6),
              Text(
                _received >= release.size
                    ? '설치를 시작합니다. 대시보드가 곧 다시 열립니다.'
                    : '받는 중 ${(_received / (1 << 20)).toStringAsFixed(0)} / $mb MB',
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('dashboard-update-error'),
                style: const TextStyle(color: AppColors.statusRed),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('나중에'),
        ),
        FilledButton.icon(
          key: const ValueKey('dashboard-update-install'),
          onPressed: _busy ? null : _install,
          icon: const Icon(Icons.download_rounded),
          label: const Text('업데이트하고 다시 시작'),
        ),
      ],
    );
  }
}
