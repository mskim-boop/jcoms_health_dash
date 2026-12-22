import 'dart:math' as math;

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/bed.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'alert_history.dart';
import 'alert_presentation.dart';
import 'dashboard_bed.dart';

List<DashboardBed> pendingAlertReadings(
  DashboardController controller,
  Iterable<DashboardBed> readings,
) =>
    readings.where(controller.visibleAlert).toList()
      ..sort((a, b) => a.status.index.compareTo(b.status.index));

Future<Bed?> showAlertsDialog(
  BuildContext context,
  DashboardController controller, {
  required bool openPending,
}) => showDialog<Bed>(
  context: context,
  barrierColor: AppColors.modalVeil.withValues(alpha: .58),
  builder: (context) {
    const maxHeight = 840.0;
    // Keep the header and tabs in place when live updates change the list size.
    final top = math.max(
      20.0,
      (MediaQuery.sizeOf(context).height - maxHeight) / 2,
    );
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.fromLTRB(20, top, 20, 20),
      backgroundColor: AppColors.cardBg,
      clipBehavior: Clip.antiAlias,
      shape: AppSpace.panelShape,
      child: ConstrainedBox(
        key: const ValueKey('alerts-dialog-panel'),
        constraints: const BoxConstraints(maxHeight: maxHeight),
        child: SizedBox(
          width: MediaQuery.sizeOf(context).width < 1200 ? 984 : 1520,
          child: _AlertsDialog(
            controller: controller,
            openPending: openPending,
          ),
        ),
      ),
    );
  },
);

double _compactInset(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 1200 ? AppSpace.x16 : AppSpace.x24;

enum _AlertTab { pending, history }

class _AlertsDialog extends StatefulWidget {
  const _AlertsDialog({required this.controller, required this.openPending});

  final DashboardController controller;
  final bool openPending;

  @override
  State<_AlertsDialog> createState() => _AlertsDialogState();
}

class _AlertsDialogState extends State<_AlertsDialog> {
  late _AlertTab _tab = widget.openPending
      ? _AlertTab.pending
      : _AlertTab.history;
  bool _saving = false;
  String? _error;
  final _pendingScroll = ScrollController();

  @override
  void dispose() {
    _pendingScroll.dispose();
    super.dispose();
  }

  Future<void> _act(DashboardBed reading, String action) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.handleAlert(reading, action);
    } catch (error) {
      if (mounted) setState(() => _error = '조치 저장 실패 · $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final readings = pendingAlertReadings(
        controller,
        controller.allBeds.map(
          (bed) =>
              DashboardBed(bed, controller.vitalFor(bed), controller.settings),
        ),
      );
      final showingPending = _tab == _AlertTab.pending;
      final message = _error ?? controller.journalError;

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(readings.length),
          if (_saving || message != null)
            _SaveNotice(saving: _saving, error: message),
          Flexible(
            child: IndexedStack(
              index: _tab.index,
              children: [
                showingPending
                    ? _pendingAlerts(readings)
                    : const SizedBox.shrink(),
                AlertHistory(
                  history: showingPending ? null : controller.alertStatistics,
                  journal: controller.alertJournal,
                  heartCorrection: controller.settings.heartCorrection,
                  journalHeartMedian: controller.journalHeartMedian,
                ),
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget _header(int count) {
    final compact = MediaQuery.sizeOf(context).width < 1200;
    final inset = compact ? AppSpace.x16 : AppSpace.x24;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          constraints: BoxConstraints(minHeight: compact ? 64 : 84),
          color: AppColors.sidebarActiveBg,
          padding: EdgeInsets.symmetric(
            horizontal: inset,
            vertical: AppSpace.x8,
          ),
          child: Row(
            children: [
              const Icon(
                Icons.notifications_outlined,
                color: AppColors.sidebarTextActive,
                size: 26,
              ),
              const SizedBox(width: AppSpace.x12),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    '전체 층 알림',
                    style: (compact ? AppType.section : AppType.title).copyWith(
                      color: AppColors.sidebarTextActive,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '닫기',
                onPressed: () => Navigator.pop(context),
                style: IconButton.styleFrom(
                  foregroundColor: AppColors.sidebarTextActive,
                  backgroundColor: AppColors.sidebarBg,
                  minimumSize: const Size.square(44),
                ),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(inset, AppSpace.x12, inset, AppSpace.x8),
          child: Wrap(
            spacing: AppSpace.x8,
            runSpacing: AppSpace.x4,
            children: [
              _tabButton(
                _AlertTab.pending,
                '처리할 알림 $count',
                Icons.assignment_late_outlined,
              ),
              _tabButton(_AlertTab.history, '알림 이력', Icons.history_rounded),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tabButton(_AlertTab tab, String label, IconData icon) {
    final selected = _tab == tab;
    return Semantics(
      selected: selected,
      child: TextButton.icon(
        onPressed: () => setState(() => _tab = tab),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 44),
          foregroundColor: selected
              ? AppColors.brandInk
              : AppColors.textSecondary,
          backgroundColor: selected
              ? AppColors.tintSurface
              : AppColors.subtleSurface,
          side: BorderSide(
            color: selected ? AppColors.floorBtnSelected : AppColors.cardBorder,
          ),
          textStyle: AppType.button,
        ),
        icon: Icon(icon, size: 19),
        label: Text(label),
      ),
    );
  }

  Widget _pendingAlerts(List<DashboardBed> readings) {
    if (readings.isEmpty) return const _PendingEmpty();
    final times = _pendingTimes(widget.controller, readings);
    readings.sort((a, b) {
      final byStage = a.status.index.compareTo(b.status.index);
      if (byStage != 0) return byStage;
      final aTime = times[a.bed.label]?.time;
      final bTime = times[b.bed.label]?.time;
      if (aTime != null && bTime != null) {
        final byTime = aTime.compareTo(bTime);
        if (byTime != 0) return byTime;
      } else if (aTime != bTime) {
        return aTime == null ? 1 : -1;
      }
      final byRoom = a.bed.room.compareTo(b.bed.room);
      return byRoom != 0 ? byRoom : a.bed.bedNo.compareTo(b.bed.bedNo);
    });

    return Scrollbar(
      controller: _pendingScroll,
      child: ListView.separated(
        controller: _pendingScroll,
        key: const ValueKey('alert-pending-list'),
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(
          _compactInset(context),
          AppSpace.x8,
          _compactInset(context),
          AppSpace.x16,
        ),
        itemCount: readings.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpace.x12),
        itemBuilder: (context, index) {
          final reading = readings[index];
          return _PendingAlertCard(
            key: ValueKey(widget.controller.alertKey(reading.bed)),
            reading: reading,
            time: times[reading.bed.label],
            disposition: widget.controller.disposition(reading.bed),
            onAction: _saving ? null : (action) => _act(reading, action),
            onLocate: () => Navigator.pop(context, reading.bed),
          );
        },
      ),
    );
  }
}

typedef _PendingTime = ({DateTime time, String label});

Map<String, _PendingTime> _pendingTimes(
  DashboardController controller,
  List<DashboardBed> readings,
) {
  // The journal stores signal transitions per patient assignment. Using the
  // transition keeps the time steady when a newer reading has the same signal.
  final awaiting = {
    for (final reading in readings) controller.alertKey(reading.bed): reading,
  };
  final times = <String, _PendingTime>{};
  for (final entry in controller.alertJournal.reversed) {
    final key = entry['key'];
    final reading = awaiting[key];
    if (reading == null) continue;
    if (controller.disposition(reading.bed) == '재확인') {
      if (entry['action'] != '재확인') continue;
      if (alertLocalTime(entry['time']) case final DateTime time) {
        times[reading.bed.label] = (time: time, label: '재확인');
      }
    } else {
      if (!entry.containsKey('signal')) continue;
      if (entry['signal'] == controller.signal(reading)) {
        final measuredAt = alertLocalTime(entry['recordedAt']);
        final seenAt = measuredAt ?? alertLocalTime(entry['time']);
        if (seenAt != null) {
          times[reading.bed.label] = (
            time: seenAt,
            label: measuredAt == null ? '감지' : '경보 측정',
          );
        }
      }
    }
    awaiting.remove(key);
    if (awaiting.isEmpty) break;
  }
  for (final reading in readings) {
    if (reading.row?.recordedAt case final DateTime date) {
      times.putIfAbsent(
        reading.bed.label,
        () => (time: date.toLocal(), label: '측정'),
      );
    }
  }
  return times;
}

final _pendingTimeFormat = DateFormat('MM.dd HH:mm');

class _PendingEmpty extends StatelessWidget {
  const _PendingEmpty();

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: double.infinity,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 24, vertical: 26),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.cardBg,
          borderRadius: BorderRadius.all(Radius.circular(12)),
          border: Border.fromBorderSide(
            BorderSide(color: AppColors.cardBorder),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_circle_outline_rounded,
                color: AppColors.statusGreen,
                size: 30,
              ),
              SizedBox(height: 6),
              Text(
                '확인할 알림이 없습니다.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 3),
              Text('새 알림이 들어오면 이곳에 표시됩니다.', textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SaveNotice extends StatelessWidget {
  const _SaveNotice({required this.saving, required this.error});

  final bool saving;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final color = saving
        ? AppColors.textPrimary
        : Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
      child: Semantics(
        liveRegion: true,
        child: Row(
          children: [
            if (saving)
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.error_outline, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                saving ? '조치 저장 중…' : error!,
                style: TextStyle(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingAlertCard extends StatelessWidget {
  const _PendingAlertCard({
    super.key,
    required this.reading,
    required this.time,
    required this.disposition,
    required this.onAction,
    required this.onLocate,
  });

  final DashboardBed reading;
  final _PendingTime? time;
  final String? disposition;
  final ValueChanged<String>? onAction;
  final VoidCallback onLocate;

  @override
  Widget build(BuildContext context) {
    final reasons = reading.reasons.join(' · ');
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${reading.bed.label}호 · ${reading.bed.name}',
          style: AppType.loud,
        ),
        const SizedBox(height: 4),
        AlertReasonText(
          reasons.isEmpty ? '현재 측정 경보 없음' : reasons,
          fontSize: 18,
          color: reading.status.color,
        ),
        if (time != null || disposition != null) ...[
          const SizedBox(height: 5),
          Wrap(
            spacing: 12,
            runSpacing: 3,
            children: [
              if (time case final stamp?)
                Text(
                  '${stamp.label} ${_pendingTimeFormat.format(stamp.time)}',
                  style: alertTimeStyle,
                ),
              if (disposition case final value?)
                Text(
                  '상태 · $value',
                  style: const TextStyle(
                    color: AppColors.floorBtnSelected,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
    final actions = _PendingActions(
      bedLabel: reading.bed.label,
      onAction: onAction,
      onLocate: onLocate,
    );
    return AlertSeveritySurface(
      condition: reading.status,
      strong: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.x16,
          vertical: AppSpace.x12,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >= 800 &&
                MediaQuery.textScalerOf(context).scale(14) <= 18;
            final details = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: AlertSeverityLabel(reading.status),
                ),
                const SizedBox(width: 12),
                Expanded(child: info),
              ],
            );
            return wide
                ? Row(
                    children: [
                      Expanded(child: details),
                      const SizedBox(width: 18),
                      actions,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [details, const SizedBox(height: 6), actions],
                  );
          },
        ),
      ),
    );
  }
}

class _PendingActions extends StatelessWidget {
  const _PendingActions({
    required this.bedLabel,
    required this.onAction,
    required this.onLocate,
  });

  final String bedLabel;
  final ValueChanged<String>? onAction;
  final VoidCallback onLocate;
  static const _touchSize = Size(48, 48);

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 4,
    alignment: WrapAlignment.end,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      TextButton.icon(
        key: ValueKey('priority-$bedLabel'),
        onPressed: onLocate,
        icon: const Icon(Icons.my_location_outlined, size: 17),
        label: const Text('침상 보기'),
        style: TextButton.styleFrom(
          minimumSize: _touchSize,
          visualDensity: VisualDensity.standard,
          foregroundColor: AppColors.floorBtnSelected,
        ),
      ),
      MenuAnchor(
        menuChildren: [
          for (final action in ['지속관찰', '30분 후 다시 확인'])
            MenuItemButton(
              style: MenuItemButton.styleFrom(
                minimumSize: _touchSize,
                visualDensity: VisualDensity.standard,
              ),
              onPressed: onAction == null ? null : () => onAction!(action),
              child: Text(action),
            ),
        ],
        builder: (context, menu, _) => OutlinedButton(
          onPressed: onAction == null
              ? null
              : () {
                  if (menu.isOpen) {
                    menu.close();
                  } else {
                    menu.open();
                  }
                },
          style: OutlinedButton.styleFrom(
            minimumSize: _touchSize,
            visualDensity: VisualDensity.standard,
            foregroundColor: AppColors.floorBtnSelected,
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('추가 조치'),
              Icon(Icons.expand_more_rounded, size: 18),
            ],
          ),
        ),
      ),
      FilledButton.icon(
        onPressed: onAction == null ? null : () => onAction!('조치완료'),
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('조치완료'),
        style: FilledButton.styleFrom(
          minimumSize: _touchSize,
          visualDensity: VisualDensity.standard,
          backgroundColor: AppColors.floorBtnSelected,
          foregroundColor: Colors.white,
          textStyle: const TextStyle(
            fontFamily: AppType.family,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ],
  );
}
