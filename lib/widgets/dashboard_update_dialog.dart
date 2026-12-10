import 'package:flutter/material.dart';

import '../services/app_update.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';

/// Non-alarm update status shown beneath the dashboard toolbar.
class DashboardUpdateBanner extends StatelessWidget {
  factory DashboardUpdateBanner.countdown({
    required DashboardRelease release,
    required int secondsLeft,
    required VoidCallback onInstall,
    required VoidCallback onPostpone,
  }) {
    final note = release.note?.trim();
    return DashboardUpdateBanner._(
      key: const ValueKey('dashboard-update-countdown'),
      title: '새 버전 ${release.version} · $secondsLeft초 뒤 설치합니다.',
      detail: const Text('설치하는 동안 대시보드가 10~20초 꺼졌다가 다시 켜집니다.'),
      note: note == null || note.isEmpty ? null : note,
      actions: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Tooltip(
            message: '1시간 뒤 다시 안내합니다.',
            child: TextButton(onPressed: onPostpone, child: const Text('나중에')),
          ),
          FilledButton.icon(
            onPressed: onInstall,
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('지금 설치'),
          ),
        ],
      ),
    );
  }

  factory DashboardUpdateBanner.downloading({
    required int bytesReceived,
    required int? totalBytes,
  }) {
    final received = _megabytes(bytesReceived);
    final hasTotal = totalBytes != null && totalBytes > 0;
    final amount = hasTotal
        ? '$received / ${_megabytes(totalBytes)} MB'
        : '$received MB';
    return DashboardUpdateBanner._(
      key: const ValueKey('dashboard-update-download'),
      title: '새 버전을 받는 중… $amount',
      detail: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: LinearProgressIndicator(
          value: hasTotal ? (bytesReceived / totalBytes).clamp(0.0, 1.0) : null,
          borderRadius: BorderRadius.circular(4),
          semanticsLabel: '새 버전 다운로드',
        ),
      ),
    );
  }

  const DashboardUpdateBanner._({
    required super.key,
    required this.title,
    required this.detail,
    this.note,
    this.actions,
  });

  final String title;
  final Widget detail;
  final String? note;
  final Widget? actions;

  static String _megabytes(int bytes) => (bytes / (1 << 20)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blue = theme.colorScheme.primary;
    final message = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: blue.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(Icons.system_update_rounded, color: blue, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: blue,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              detail,
              if (note != null) ...[
                const SizedBox(height: 2),
                Text(
                  '업데이트 노트 · $note',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: Color.alphaBlend(blue.withValues(alpha: 0.05), AppColors.cardBg),
        border: Border.all(color: blue.withValues(alpha: 0.28)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final buttons = actions;
          if (buttons == null) return message;
          if (constraints.maxWidth < 620) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                message,
                const SizedBox(height: 4),
                Align(alignment: Alignment.centerRight, child: buttons),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: message),
              const SizedBox(width: 16),
              buttons,
            ],
          );
        },
      ),
    );
  }
}

/// Ask before replacing this dashboard with the hub's newer build, then
/// download it and restart into it.
Future<void> showDashboardUpdateDialog(
  BuildContext context,
  DashboardController controller,
) {
  final release = controller.dashboardUpdate;
  if (release == null || controller.installingUpdate) return Future.value();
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) => _buildDialog(context),
  );

  Widget _buildDialog(BuildContext context) {
    final release = widget.release;
    final current = widget.controller.dashboardVersion ?? '알 수 없음';
    final mb = (release.size / (1 << 20)).toStringAsFixed(0);
    final autoInstalling = !_busy && widget.controller.installingUpdate;
    final received = _busy ? _received : widget.controller.updateReceived;
    return AlertDialog(
      key: const ValueKey('dashboard-update-dialog'),
      scrollable: true,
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
            if (_busy || autoInstalling) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: release.size > 0
                    ? (received / release.size).clamp(0.0, 1.0)
                    : null,
              ),
              const SizedBox(height: 6),
              Text(
                release.size > 0 && received >= release.size
                    ? '설치를 시작합니다. 대시보드가 곧 다시 열립니다.'
                    : '받는 중 ${(received / (1 << 20)).toStringAsFixed(0)} / $mb MB',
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
          child: Text(autoInstalling ? '닫기' : '나중에'),
        ),
        FilledButton.icon(
          key: const ValueKey('dashboard-update-install'),
          onPressed: _busy || autoInstalling ? null : _install,
          icon: const Icon(Icons.download_rounded),
          label: const Text('업데이트하고 다시 시작'),
        ),
      ],
    );
  }
}
