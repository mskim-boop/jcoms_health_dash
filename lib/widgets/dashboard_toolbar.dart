import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';

class DashboardToolbar extends StatelessWidget {
  const DashboardToolbar({
    super.key,
    required this.onAlerts,
    this.pendingAlertCount = 0,
    required this.onSettings,
    required this.onFirmwareUpdate,
    this.dashboardUpdate,
    this.onDashboardUpdate,
    this.autoUpdateWaitsForAlerts = false,
    this.autoUpdateError,
  });

  final VoidCallback onAlerts;
  final int pendingAlertCount;
  final VoidCallback onSettings;
  final VoidCallback onFirmwareUpdate;

  /// Version of a newer dashboard build on the hub; shows the update button.
  final String? dashboardUpdate;
  final VoidCallback? onDashboardUpdate;
  final bool autoUpdateWaitsForAlerts;
  final String? autoUpdateError;

  Widget _updateAction(bool compact) {
    final button = FilledButton.tonalIcon(
      key: const ValueKey('dashboard-app-update'),
      onPressed: onDashboardUpdate,
      icon: const Icon(Icons.system_update_rounded, size: 18),
      label: Text(compact ? '새 버전' : '새 버전 업데이트'),
    );
    final error = autoUpdateError;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (error == null)
          button
        else
          Tooltip(message: '자동 설치 실패: $error\n30분 뒤 다시 시도', child: button),
        if (autoUpdateWaitsForAlerts)
          const Text(
            '알림 처리 후 자동 설치',
            style: TextStyle(fontSize: 12, color: AppColors.textPrimary),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 1200;
      final pinFirmware =
          constraints.maxWidth < 960 || (compact && dashboardUpdate != null);
      final controlHeight = compact ? 36.0 : 44.0;
      final controlText = compact ? AppType.caption : AppType.button;
      final alertColor = pendingAlertCount > 0
          ? AppColors.statusRed
          : AppColors.brandInk;
      final controlStyle = OutlinedButton.styleFrom(
        textStyle: controlText,
        minimumSize: Size(0, controlHeight),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppSpace.x12 : AppSpace.x16,
        ),
      );
      return Container(
        constraints: BoxConstraints(minHeight: compact ? 64 : 76),
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppSpace.x20 : AppSpace.x32,
          vertical: AppSpace.x8,
        ),
        color: AppColors.cardBg,
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: compact ? 10 : 16,
            runSpacing: 6,
            children: [
              Image.asset(
                'assets/icons/jcoms.png',
                width: compact ? 106 : 128,
                height: 38,
                fit: BoxFit.contain,
                semanticLabel: 'JCOMS',
              ),
              Wrap(
                spacing: compact ? AppSpace.x8 : AppSpace.x12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const _SourceStatus(),
                  if (dashboardUpdate != null) _updateAction(compact),
                  _DashboardClock(compact: compact),
                  OutlinedButton.icon(
                    onPressed: onAlerts,
                    style: controlStyle.copyWith(
                      foregroundColor: WidgetStatePropertyAll(alertColor),
                      backgroundColor: WidgetStatePropertyAll(
                        pendingAlertCount > 0
                            ? AppColors.riskSurface
                            : AppColors.cardBg,
                      ),
                      side: WidgetStatePropertyAll(
                        BorderSide(
                          color: pendingAlertCount > 0
                              ? AppColors.riskBorder
                              : AppColors.strongBorder,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.notifications_outlined, size: 20),
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('알림'),
                        if (pendingAlertCount > 0) ...[
                          const SizedBox(width: 6),
                          Badge.count(
                            count: pendingAlertCount,
                            backgroundColor: AppColors.statusRed,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (pinFirmware)
                    IconButton.outlined(
                      key: const ValueKey('dashboard-firmware-update'),
                      tooltip: '펌웨어 업데이트',
                      onPressed: onFirmwareUpdate,
                      icon: const Icon(
                        Icons.system_update_alt_rounded,
                        size: 18,
                      ),
                    )
                  else
                    OutlinedButton.icon(
                      key: const ValueKey('dashboard-firmware-update'),
                      onPressed: onFirmwareUpdate,
                      icon: const Icon(
                        Icons.system_update_alt_rounded,
                        size: 18,
                      ),
                      label: const Text('펌웨어 업데이트'),
                      style: controlStyle,
                    ),
                  OutlinedButton.icon(
                    onPressed: onSettings,
                    icon: const Icon(Icons.settings_outlined, size: 20),
                    label: const Text('전체 설정'),
                    style: controlStyle,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _DashboardClock extends StatefulWidget {
  const _DashboardClock({required this.compact});

  final bool compact;

  @override
  State<_DashboardClock> createState() => _DashboardClockState();
}

class _DashboardClockState extends State<_DashboardClock> {
  static final _dateTime = DateFormat('yyyy.MM.dd  HH:mm:ss');
  DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.schedule_outlined,
          size: 17,
          color: AppColors.floorBtnSelected,
        ),
        const SizedBox(width: 7),
        Text(
          widget.compact
              ? _dateTime.format(_now)
              : '현재 시각  ${_dateTime.format(_now)}',
          semanticsLabel: '현재 시각 ${_dateTime.format(_now)}',
          style: TextStyle(
            fontSize: widget.compact ? 13 : 16,
            fontWeight: FontWeight.w700,
            fontFeatures: AppType.tabular,
          ),
        ),
      ],
    );
  }
}

/// Live hub link state; hidden while recorded CSV is played back.
class _SourceStatus extends StatelessWidget {
  const _SourceStatus();

  @override
  Widget build(BuildContext context) {
    final (live, error) = context.select(
      (DashboardController c) => (c.isLive, c.liveError),
    );
    if (!live) return const SizedBox.shrink();
    final ok = error == null;
    final color = ok ? AppColors.statusGreen : AppColors.offlineInk;
    return Tooltip(
      message: error ?? '허브에서 실시간 값을 받고 있습니다.',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ok ? AppColors.okSurface : AppColors.offlineSurface,
          border: Border.all(
            color: ok ? AppColors.okBorder : AppColors.offlineBorder,
          ),
          borderRadius: const BorderRadius.all(AppSpace.r8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.x8,
            vertical: AppSpace.x4,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                ok ? Icons.sensors : Icons.sensors_off,
                size: 18,
                color: color,
              ),
              const SizedBox(width: AppSpace.x4),
              Text(
                ok ? '실시간 수신' : '허브 연결 끊김',
                style: AppType.caption.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
