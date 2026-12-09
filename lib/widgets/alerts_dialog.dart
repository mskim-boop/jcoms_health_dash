import 'package:flutter/material.dart';

import '../models/bed.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'alert_history.dart';
import 'dashboard_bed.dart';
import 'record_page.dart';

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
}) => showRecordDialog<Bed>(
  context,
  (_) => _AlertsDialog(controller: controller, openPending: openPending),
);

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
      final message = _error ?? controller.journalError;

      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            const SizedBox(height: 12),
            SegmentedButton<_AlertTab>(
              expandedInsets: EdgeInsets.zero,
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: _AlertTab.pending,
                  label: Text('처리할 알림 ${readings.length}'),
                ),
                const ButtonSegment(
                  value: _AlertTab.history,
                  label: Text('알림 이력'),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (selection) =>
                  setState(() => _tab = selection.single),
            ),
            if (_saving || message != null)
              _SaveNotice(saving: _saving, error: message),
            Expanded(
              child: IndexedStack(
                index: _tab.index,
                sizing: StackFit.expand,
                children: [
                  _pendingAlerts(readings),
                  AlertHistory(
                    history: _tab == _AlertTab.history
                        ? controller.alertStatistics
                        : null,
                    journal: controller.alertJournal,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _header(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
    decoration: BoxDecoration(
      color: AppColors.sidebarActiveBg,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        const Icon(Icons.notifications_outlined, color: Colors.white),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            header: true,
            child: const Text(
              '전체 층 알림',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: '닫기',
          color: Colors.white,
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    ),
  );

  Widget _pendingAlerts(List<DashboardBed> readings) {
    if (readings.isEmpty) {
      return const Center(child: RecordEmpty(message: '확인할 알림이 없습니다.'));
    }
    return ListView.separated(
      key: const ValueKey('alert-pending-list'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      itemCount: readings.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final reading = readings[index];
        return _PendingAlertCard(
          reading: reading,
          disposition: widget.controller.disposition(reading.bed),
          onAction: _saving ? null : (action) => _act(reading, action),
          onLocate: () => Navigator.pop(context, reading.bed),
        );
      },
    );
  }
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
      padding: const EdgeInsets.only(top: 8),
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
    required this.reading,
    required this.disposition,
    required this.onAction,
    required this.onLocate,
  });

  final DashboardBed reading;
  final String? disposition;
  final ValueChanged<String>? onAction;
  final VoidCallback onLocate;

  @override
  Widget build(BuildContext context) {
    final status = reading.status;
    final reasons = reading.reasons.join(' · ');
    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: status.tint,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                child: Text(
                  status.label,
                  style: TextStyle(
                    color: status.color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            Text(
              '${reading.bed.label}호 · ${reading.bed.name}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        if (reasons.isNotEmpty) ...[const SizedBox(height: 4), Text(reasons)],
        if (disposition case final String value) ...[
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              color: AppColors.floorBtnSelected,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          key: ValueKey('priority-${reading.bed.label}'),
          onPressed: onLocate,
          icon: const Icon(Icons.my_location_outlined, size: 16),
          label: const Text('침상 보기'),
        ),
        for (final action in ['조치완료', '지속관찰', '30분 후 다시 확인'])
          OutlinedButton(
            onPressed: onAction == null ? null : () => onAction!(action),
            child: Text(action),
          ),
      ],
    );
    return RecordCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 840) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [detail, const SizedBox(height: 4), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: detail),
              const SizedBox(width: 16),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * .60,
                ),
                child: actions,
              ),
            ],
          );
        },
      ),
    );
  }
}
