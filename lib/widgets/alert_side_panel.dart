import 'package:flutter/material.dart';

import '../models/bed.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'alert_history.dart';
import 'dashboard_bed.dart';

enum AlertPanelTab { pending, history }

class AlertSidePanel extends StatefulWidget {
  const AlertSidePanel({
    super.key,
    required this.controller,
    required this.readings,
    required this.tab,
    required this.onTabChanged,
    required this.onLocate,
    required this.onClose,
  });
  final DashboardController controller;
  final List<DashboardBed> readings;
  final AlertPanelTab tab;
  final ValueChanged<AlertPanelTab> onTabChanged;
  final ValueChanged<Bed> onLocate;
  final VoidCallback onClose;
  @override
  State<AlertSidePanel> createState() => _AlertSidePanelState();
}

class _AlertSidePanelState extends State<AlertSidePanel> {
  bool saving = false;
  String? error;
  Future<void> act(DashboardBed r, String action) async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.controller.handleAlert(r, action);
    } catch (e) {
      if (mounted) setState(() => error = '조치 저장 실패 · $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final message = error ?? controller.journalError;
    return Material(
      color: AppColors.pageBg,
      elevation: 4,
      child: SafeArea(
        child: Column(
          children: [
            ListTile(
              title: const Text(
                '전체 층 알림',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              trailing: IconButton(
                tooltip: '알림창 숨기기',
                icon: const Icon(Icons.close),
                onPressed: widget.onClose,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SegmentedButton<AlertPanelTab>(
                expandedInsets: EdgeInsets.zero,
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: AlertPanelTab.pending,
                    label: Text('처리할 알림 ${widget.readings.length}'),
                  ),
                  const ButtonSegment(
                    value: AlertPanelTab.history,
                    label: Text('알림 이력'),
                  ),
                ],
                selected: {widget.tab},
                onSelectionChanged: (selection) =>
                    widget.onTabChanged(selection.single),
              ),
            ),
            if (message != null)
              Padding(padding: const EdgeInsets.all(12), child: Text(message)),
            Expanded(
              child: IndexedStack(
                index: widget.tab.index,
                sizing: StackFit.expand,
                children: [
                  _pendingAlerts(),
                  AlertHistory(
                    history: widget.tab == AlertPanelTab.history
                        ? controller.alertStatistics
                        : null,
                    journal: controller.alertJournal,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pendingAlerts() {
    if (widget.readings.isEmpty) {
      return const Center(child: Text('확인할 알림이 없습니다.'));
    }
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final r in widget.readings)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${r.status.label} · ${r.bed.label}호 · ${r.bed.name}',
                    style: TextStyle(
                      color: r.status.color,
                      fontWeight: FontWeight.bold,
                      fontSize: 17,
                    ),
                  ),
                  Text(r.reasons.join(' · ')),
                  if (widget.controller.disposition(r.bed)
                      case final String state)
                    Text(
                      state,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  TextButton(
                    key: ValueKey('priority-${r.bed.label}'),
                    onPressed: () => widget.onLocate(r.bed),
                    child: const Text('침상 보기'),
                  ),
                  Wrap(
                    spacing: 5,
                    children: [
                      for (final action in ['조치완료', '지속관찰', '30분 후 다시 확인'])
                        OutlinedButton(
                          onPressed: saving ? null : () => act(r, action),
                          child: Text(action),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
