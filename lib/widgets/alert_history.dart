import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../logic/alert_statistics.dart';
import '../logic/record_range.dart';
import '../models/vital_level.dart';
import '../theme/app_theme.dart';
import 'record_page.dart';

const _pageSize = 12;
final _alertTime = DateFormat('yyyy.MM.dd HH:mm:ss');

enum _Severity {
  all('전체 단계', null),
  caution('주의', VitalLevel.orange),
  danger('위험', VitalLevel.red);

  const _Severity(this.label, this.level);

  final String label;
  final VitalLevel? level;
}

enum _HistoryView { measurements, actions }

/// Measurement episodes are metric-specific, while the journal is bed-level.
/// Keep both available without assigning an action to an unverified episode.
class AlertHistory extends StatefulWidget {
  const AlertHistory({super.key, required this.history, required this.journal});

  // Null while the history tab is hidden, so we don't compute statistics for it.
  final AlertStatistics? history;
  final List<Map<String, dynamic>> journal;

  @override
  State<AlertHistory> createState() => _AlertHistoryState();
}

class _AlertHistoryState extends State<AlertHistory> {
  _HistoryView _view = _HistoryView.measurements;
  RecordPeriod _period = RecordPeriod.day;
  _Severity _severity = _Severity.all;
  int _floor = 0;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final history = widget.history;
    if (history == null) return const SizedBox.shrink();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: SegmentedButton<_HistoryView>(
            expandedInsets: EdgeInsets.zero,
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: _HistoryView.measurements,
                label: Text('측정 경보'),
              ),
              ButtonSegment(value: _HistoryView.actions, label: Text('조치 기록')),
            ],
            selected: {_view},
            onSelectionChanged: (selection) =>
                setState(() => _view = selection.single),
          ),
        ),
        Expanded(
          child: _view == _HistoryView.measurements
              ? _measurements(history)
              : _journal(),
        ),
      ],
    );
  }

  Widget _measurements(AlertStatistics history) {
    final range = _period.range(
      history.firstRecordedAt,
      history.lastRecordedAt,
    );
    final alerts = range == null
        ? const <AlertEvent>[]
        : history.events
              .where(
                (alert) =>
                    range.contains(alert.recordedAt) &&
                    (_floor == 0 || _floor == alert.bed.floor) &&
                    (_severity.level == null || _severity.level == alert.level),
              )
              .toList();
    final pageCount = (alerts.length / _pageSize).ceil();
    final page = _page.clamp(0, pageCount > 0 ? pageCount - 1 : 0);

    return ListView(
      key: const ValueKey('alert-measurement-history'),
      padding: const EdgeInsets.all(12),
      children: [
        RecordFilters(
          period: _period,
          floor: _floor,
          range: range,
          onPeriodChanged: (value) => setState(() {
            _period = value;
            _page = 0;
          }),
          onFloorChanged: (value) => setState(() {
            _floor = value;
            _page = 0;
          }),
          extraFilter: RecordFilter(
            label: '단계',
            value: _severity,
            options: {
              for (final option in _Severity.values) option: option.label,
            },
            onChanged: (value) => setState(() {
              _severity = value;
              _page = 0;
            }),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
          child: Row(
            children: [
              Text(
                '총 ${recordCountFormat.format(alerts.length)}건',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (pageCount > 1)
                Expanded(
                  child: RecordPagination(
                    page: page,
                    pageCount: pageCount,
                    onPageChanged: (page) => setState(() => _page = page),
                  ),
                ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            '같은 유형과 단계가 이어지면 침상별로 1건으로 집계합니다.',
            style: recordSecondaryStyle,
          ),
        ),
        if (alerts.isEmpty)
          RecordEmpty(
            message: range == null
                ? '기록 시각이 있는 측정 데이터가 없습니다.'
                : '선택한 조건에 해당하는 알림이 없습니다.',
          )
        else
          for (final alert in alerts.skip(page * _pageSize).take(_pageSize))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _MeasurementCard(alert),
            ),
      ],
    );
  }

  Widget _journal() {
    final journal = widget.journal;
    return ListView.builder(
      key: const ValueKey('alert-action-history'),
      padding: const EdgeInsets.all(12),
      itemCount: journal.isEmpty ? 2 : journal.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              '침상별 조치와 상태 변경을 최신순으로 표시합니다.',
              style: recordSecondaryStyle,
            ),
          );
        }
        if (journal.isEmpty) {
          return const RecordEmpty(message: '저장된 조치 기록이 없습니다.');
        }
        final entry = journal[journal.length - index];
        final time = DateTime.tryParse(entry['time']?.toString() ?? '');
        final reason = entry['reason']?.toString() ?? '';
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: RecordCard(
            title: '${entry['bed']}호 · ${entry['patient']}',
            trailing: Text(
              '${entry['action']}',
              style: const TextStyle(
                color: AppColors.floorBtnSelected,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (reason.isNotEmpty) Text(reason),
                Text(
                  time == null ? '시각 확인 불가' : _alertTime.format(time.toLocal()),
                  style: recordSecondaryStyle,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MeasurementCard extends StatelessWidget {
  const _MeasurementCard(this.alert);

  final AlertEvent alert;

  @override
  Widget build(BuildContext context) {
    final value = [
      alert.value.toStringAsFixed(2),
      if (alert.metric.unit.isNotEmpty) alert.metric.unit,
    ].join(' ');
    return RecordCard(
      title: '${alert.bed.label}호 · ${alert.bed.name}',
      trailing: _LevelLabel(alert.level),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${alert.metric.label} · $value'),
          Text(
            _alertTime.format(alert.recordedAt),
            style: recordSecondaryStyle,
          ),
        ],
      ),
    );
  }
}

class _LevelLabel extends StatelessWidget {
  const _LevelLabel(this.level);

  final VitalLevel level;

  @override
  Widget build(BuildContext context) {
    final danger = level == VitalLevel.red;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: danger ? AppColors.statusRed : AppColors.statusOrange,
            shape: BoxShape.circle,
          ),
          child: const SizedBox.square(dimension: 8),
        ),
        const SizedBox(width: 5),
        Text(danger ? '위험' : '주의', style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}
