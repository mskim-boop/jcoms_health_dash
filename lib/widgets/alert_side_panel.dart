import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/bed.dart';
import '../state/dashboard_controller.dart';
import 'dashboard_bed.dart';

class AlertSidePanel extends StatefulWidget {
  const AlertSidePanel({
    super.key,
    required this.controller,
    required this.readings,
    required this.onLocate,
    required this.onClose,
  });
  final DashboardController controller;
  final List<DashboardBed> readings;
  final ValueChanged<Bed> onLocate;
  final VoidCallback onClose;
  @override
  State<AlertSidePanel> createState() => _AlertSidePanelState();
}

class _AlertSidePanelState extends State<AlertSidePanel> {
  bool logs = false;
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
    final journal = widget.controller.alertJournal;
    return Material(
      color: const Color(0xfff4f7fc),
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
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text('알림 ${widget.readings.length}'),
                ),
                const ButtonSegment(value: true, label: Text('로그')),
              ],
              selected: {logs},
              onSelectionChanged: (v) => setState(() => logs = v.first),
            ),
            if (error != null || widget.controller.journalError != null)
              Text(error ?? widget.controller.journalError!),
            Expanded(
              child: logs
                  ? ListView.builder(
                      itemCount: journal.length,
                      itemBuilder: (context, index) {
                        final e = journal[journal.length - index - 1];
                        final time = DateFormat(
                          'MM.dd HH:mm:ss',
                        ).format(DateTime.parse(e['time']).toLocal());
                        return ListTile(
                          title: Text('${e['bed']} · ${e['patient']}'),
                          subtitle: Text(
                            '$time  ${e['action']}\n${e['reason']}',
                          ),
                        );
                      },
                    )
                  : widget.readings.isEmpty
                  ? const Center(child: Text('확인할 알림이 없습니다.'))
                  : ListView(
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
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  TextButton(
                                    key: ValueKey('priority-${r.bed.label}'),
                                    onPressed: () => widget.onLocate(r.bed),
                                    child: const Text('침상 보기'),
                                  ),
                                  Wrap(
                                    spacing: 5,
                                    children: [
                                      for (final action in [
                                        '조치완료',
                                        '지속관찰',
                                        '30분 후 다시 확인',
                                      ])
                                        OutlinedButton(
                                          onPressed: saving
                                              ? null
                                              : () => act(r, action),
                                          child: Text(action),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
