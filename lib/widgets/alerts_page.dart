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

class AlertsPage extends StatefulWidget {
  const AlertsPage({super.key, required this.history});

  final AlertStatistics history;

  @override
  State<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends State<AlertsPage> {
  RecordPeriod _period = RecordPeriod.day;
  _Severity _severity = _Severity.all;
  int _floor = 0;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final history = widget.history;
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

    return RecordPage(
      title: '최근 알림',
      recordHint: '베드별로 같은 유형과 단계가 이어지면 1건으로 집계합니다.',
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
        const SizedBox(height: 16),
        RecordCard(
          title: '알림 이력',
          trailing: Text(
            '총 ${recordCountFormat.format(alerts.length)}건',
            style: recordSecondaryStyle,
          ),
          child: alerts.isEmpty
              ? RecordEmpty(
                  message: range == null
                      ? '기록 시각이 있는 측정 데이터가 없습니다.'
                      : '선택한 조건에 해당하는 알림이 없습니다.',
                )
              : Column(
                  children: [
                    RecordTable(
                      firstColumnFlex: 1.8,
                      columns: const ['발생 시각', '호실·환자', '유형', '단계', '측정값'],
                      rows: alerts
                          .skip(page * _pageSize)
                          .take(_pageSize)
                          .map(
                            (alert) => [
                              Text(_alertTime.format(alert.recordedAt)),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    alert.bed.label,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(alert.bed.name),
                                ],
                              ),
                              Text(alert.metric.label),
                              _LevelLabel(alert.level),
                              Text(
                                [
                                  alert.value.toStringAsFixed(2),
                                  if (alert.metric.unit.isNotEmpty)
                                    alert.metric.unit,
                                ].join(' '),
                              ),
                            ],
                          ),
                    ),
                    if (pageCount > 1)
                      RecordPagination(
                        page: page,
                        pageCount: pageCount,
                        onPageChanged: (page) => setState(() => _page = page),
                      ),
                  ],
                ),
        ),
      ],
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
