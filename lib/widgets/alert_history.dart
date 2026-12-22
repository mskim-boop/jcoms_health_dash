// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../logic/alert_statistics.dart';
import '../logic/record_range.dart';
import '../models/vital_level.dart';
import '../models/heart_correction.dart';
import '../theme/app_theme.dart';
import 'alert_presentation.dart';
import 'dashboard_bed.dart';
import 'record_page.dart';

const _pageSize = 12;
final _alertTime = DateFormat('yyyy.MM.dd HH:mm:ss');
const _viewInsets = EdgeInsets.fromLTRB(24, 0, 24, 18);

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
  const AlertHistory({
    super.key,
    required this.history,
    required this.journal,
    this.heartCorrection = HeartCorrection.raw,
    this.journalHeartMedian,
  });

  // Null while the history tab is hidden, so we don't compute statistics for it.
  final AlertStatistics? history;
  final List<Map<String, dynamic>> journal;
  final HeartCorrection heartCorrection;
  final double? Function(Map<String, dynamic>)? journalHeartMedian;

  @override
  State<AlertHistory> createState() => _AlertHistoryState();
}

class _AlertHistoryState extends State<AlertHistory> {
  _HistoryView _view = _HistoryView.measurements;
  // Keep both defaults until the user chooses a period for this dialog.
  RecordPeriod? _selection;
  RecordRange? _custom;
  RecordPeriod get _period =>
      _selection ??
      (_view == _HistoryView.actions ? RecordPeriod.all : RecordPeriod.day);
  _Severity _severity = _Severity.all;
  int _floor = 0;
  int _page = 0;
  final _measurementScroll = ScrollController();
  final _journalScroll = ScrollController();

  @override
  void dispose() {
    _measurementScroll.dispose();
    _journalScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = widget.history;
    if (history == null) return const SizedBox.shrink();

    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
            child: Wrap(
              spacing: 6,
              children: [
                _viewButton(
                  _HistoryView.measurements,
                  '측정 경보',
                  Icons.monitor_heart_outlined,
                ),
                _viewButton(
                  _HistoryView.actions,
                  '조치 기록',
                  Icons.assignment_turned_in_outlined,
                ),
              ],
            ),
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

  Widget _viewButton(_HistoryView view, String text, IconData icon) {
    final selected = view == _view;
    return Semantics(
      selected: selected,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 40),
          foregroundColor: selected
              ? AppColors.floorBtnSelected
              : AppColors.textPrimary,
          backgroundColor: selected
              ? AppColors.cardBg
              : AppColors.subtleSurface,
          side: selected ? const BorderSide(color: AppColors.cardBorder) : null,
          textStyle: TextStyle(
            fontFamily: AppType.family,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: () => setState(() => _view = view),
        icon: Icon(icon, size: 18),
        label: Text(text),
      ),
    );
  }

  Widget _filters(RecordRange? range) => RecordFilters(
    period: _period,
    floor: _floor,
    range: range,
    lastCustom: _custom,
    onCustomRange: (value) => setState(() {
      _selection = RecordPeriod.custom;
      _custom = value;
      _page = 0;
    }),
    onPeriodChanged: (value) => setState(() {
      _selection = value;
      _page = 0;
    }),
    onFloorChanged: (value) => setState(() {
      _floor = value;
      _page = 0;
    }),
    extraFilter: RecordFilter(
      label: '단계',
      value: _severity,
      options: {for (final option in _Severity.values) option: option.label},
      onChanged: (value) => setState(() {
        _severity = value;
        _page = 0;
      }),
    ),
  );

  Widget _measurements(AlertStatistics history) {
    final range = _period == RecordPeriod.custom
        ? _custom
        : _period.range(history.firstRecordedAt, history.lastRecordedAt);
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

    return Scrollbar(
      controller: _measurementScroll,
      child: ListView(
        controller: _measurementScroll,
        key: const ValueKey('alert-measurement-history'),
        padding: _viewInsets,
        children: [
          _filters(range),
          if (range != null &&
              range.isCustom &&
              (history.firstRecordedAt == null ||
                  range.start.isBefore(history.firstRecordedAt!)))
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '측정 경보는 대시보드에 불러온 측정 기록에서만 조회합니다.',
                style: recordSecondaryStyle,
              ),
            ),
          _HistorySummary(
            count: alerts.length,
            description: '같은 유형·단계가 이어지면 침상별로 1건으로 집계합니다.',
            pagination: pageCount > 1
                ? RecordPagination(
                    page: page,
                    pageCount: pageCount,
                    onPageChanged: (page) => setState(() => _page = page),
                  )
                : null,
          ),
          if (alerts.isEmpty)
            RecordEmpty(
              message: range == null
                  ? '기록 시각이 있는 측정 데이터가 없습니다.'
                  : '선택한 조건에 해당하는 알림이 없습니다.',
            )
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Column(
                children: [
                  const _HistoryHeader(),
                  for (final (index, alert)
                      in alerts.skip(page * _pageSize).take(_pageSize).indexed)
                    _HistoryLine(
                      alternate: index.isOdd,
                      condition: alert.level == VitalLevel.red
                          ? BedCondition.danger
                          : BedCondition.caution,
                      patient: '${alert.bed.label}호 · ${alert.bed.name}',
                      reason: _measurementText(alert, widget.heartCorrection),
                      time: alert.recordedAt,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _journal() {
    DateTime? timeOf(Map<String, dynamic> entry) =>
        alertLocalTime(entry['time']);
    final range = _period == RecordPeriod.custom
        ? _custom
        : _period.range(
            widget.journal.map(timeOf).nonNulls.firstOrNull,
            widget.journal.reversed.map(timeOf).nonNulls.firstOrNull,
          );
    final journal = widget.journal.where((entry) {
      if (_period != RecordPeriod.all) {
        final time = timeOf(entry);
        if (time == null || range == null || !range.contains(time)) {
          return false;
        }
      }
      if (_floor != 0 && !'${entry['bed']}'.startsWith('$_floor')) return false;
      return switch (_severity) {
        _Severity.all => true,
        _Severity.caution => _journalCondition(entry) == BedCondition.caution,
        _Severity.danger => _journalCondition(entry) == BedCondition.danger,
      };
    }).toList();
    return Scrollbar(
      controller: _journalScroll,
      child: ListView.builder(
        controller: _journalScroll,
        key: const ValueKey('alert-action-history'),
        padding: _viewInsets,
        itemCount: journal.isEmpty ? 2 : journal.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              children: [
                _filters(range),
                _HistorySummary(
                  count: journal.length,
                  description:
                      '침상별 조치와 상태 변경을 최신순으로 표시합니다. 경보 단계는 기록 당시 기준이며, 심박값은 현재 보정 설정을 반영합니다.',
                ),
              ],
            );
          }
          if (journal.isEmpty) {
            return RecordEmpty(
              message: widget.journal.isEmpty
                  ? '저장된 조치 기록이 없습니다.'
                  : '선택한 조건에 해당하는 조치 기록이 없습니다.',
            );
          }
          if (index == 1) {
            return const ClipRRect(
              borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
              child: _HistoryHeader(showAction: true),
            );
          }
          final entry = journal[journal.length + 1 - index];
          final line = _HistoryLine(
            alternate: index.isOdd,
            condition: _journalCondition(entry),
            patient: '${entry['bed']}호 · ${entry['patient']}',
            reason: _journalReason(
              entry,
              widget.heartCorrection,
              widget.journalHeartMedian,
            ),
            time: alertLocalTime(entry['time']),
            action: entry['action']?.toString() ?? '—',
          );
          return index == journal.length + 1
              ? ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(10),
                  ),
                  child: line,
                )
              : line;
        },
      ),
    );
  }
}

String _measurementText(
  AlertEvent alert,
  HeartCorrection correction,
) => switch (alert.metric) {
  AlertMetric.heart =>
    '심박 ${alert.value.toStringAsFixed(correction == HeartCorrection.quarterSwing ? 1 : 0)} BPM',
  AlertMetric.respiration => '호흡 ${alert.value.toStringAsFixed(0)} RPM',
  AlertMetric.fall => '낙상 ${alert.level.fallAlertText}',
};

// The journal records the actual historical action and severity. Render its
// heart reading with the current display preference using the captured raw
// value; older records contain only the rounded original in the reason.
String _journalReason(
  Map<String, dynamic> entry,
  HeartCorrection correction,
  double? Function(Map<String, dynamic>)? journalHeartMedian,
) {
  final reason = (entry['reason']?.toString() ?? '').replaceAll(
    '낙상 위험',
    '낙상 의심',
  );
  final raw = entry['heartRaw'] as num?;
  if (raw == null && correction == HeartCorrection.raw) return reason;
  return reason.replaceAllMapped(
    RegExp(r'(심박 (?:위험|주의) )([0-9]+(?:\.[0-9]+)?) BPM'),
    (match) {
      final heart = heartRateForDisplay(
        raw?.toDouble() ?? double.tryParse(match[2]!),
        correction,
        median: correction == HeartCorrection.quarterSwing
            ? (entry.containsKey('heartMedian')
                  ? (entry['heartMedian'] as num?)?.toDouble()
                  : journalHeartMedian?.call(entry))
            : null,
      );
      final value = correction == HeartCorrection.quarterSwing && heart.isFinite
          ? heart.toStringAsFixed(1)
          : formatBedReading(heart);
      return '${match[1]}$value BPM';
    },
  );
}

final _recordedSeverity = RegExp(
  r'^(?:낙상 (위험|의심|주의)|(?:심박|호흡) (위험|주의))(?: |$)',
);

BedCondition? _journalCondition(Map<String, dynamic> entry) {
  // Transition entries have the original signal. Older entries and manual
  // actions only have the recorded reason; never use the bed's current state.
  final levels = entry['signal']?.toString().split('/');
  if (levels != null && levels.contains('red')) return BedCondition.danger;
  if (levels != null && levels.contains('orange')) return BedCondition.caution;
  if (entry['action'] == '위험') return BedCondition.danger;
  if (entry['action'] == '주의') return BedCondition.caution;

  final recordedLevels = [
    for (final reason in (entry['reason']?.toString() ?? '').split(' · '))
      _recordedSeverity.firstMatch(reason),
  ];
  final labels = recordedLevels.map((match) => match?[1] ?? match?[2]);
  if (labels.contains('위험') || labels.contains('의심')) {
    return BedCondition.danger;
  }
  if (labels.contains('주의')) return BedCondition.caution;
  return null;
}

class _HistorySummary extends StatelessWidget {
  const _HistorySummary({
    required this.count,
    required this.description,
    this.pagination,
  });

  final int count;
  final String description;
  final Widget? pagination;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 12,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '총 ${recordCountFormat.format(count)}건',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(description, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
        if (pagination case final controls?)
          IntrinsicWidth(child: controls)
        else
          const SizedBox(height: 40),
      ],
    ),
  );
}

const _columnHeaderStyle = TextStyle(
  color: AppColors.floorBtnSelected,
  fontSize: 15,
  fontWeight: FontWeight.w700,
);

class _HistoryHeader extends StatelessWidget {
  const _HistoryHeader({this.showAction = false});

  final bool showAction;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppColors.tintSurface,
    child: _HistoryColumns(
      isHeader: true,
      stage: const Text('단계', style: _columnHeaderStyle),
      patient: const Text('호실 · 환자', style: _columnHeaderStyle),
      detail: Text(showAction ? '경보 사유' : '경보 내용', style: _columnHeaderStyle),
      time: Text(showAction ? '기록 시각' : '발생 시각', style: _columnHeaderStyle),
      action: showAction
          ? const Text('조치 / 변경', style: _columnHeaderStyle)
          : null,
    ),
  );
}

class _HistoryLine extends StatelessWidget {
  const _HistoryLine({
    required this.condition,
    required this.patient,
    required this.reason,
    required this.time,
    this.action,
    required this.alternate,
  });

  final bool alternate;
  final BedCondition? condition;
  final String patient;
  final String reason;
  final DateTime? time;
  final String? action;

  @override
  Widget build(BuildContext context) => AlertSeveritySurface(
    condition: condition,
    alternate: alternate,
    child: _HistoryColumns(
      stage: AlertSeverityLabel(condition),
      patient: Text(
        patient,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
      detail: AlertReasonText(reason.isEmpty ? '—' : reason),
      time: Text(
        time == null ? '시각 확인 불가' : _alertTime.format(time!),
        style: alertTimeStyle,
      ),
      action: action == null
          ? null
          : Text(
              action!,
              style: const TextStyle(
                color: AppColors.floorBtnSelected,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
    ),
  );
}

class _HistoryColumns extends StatelessWidget {
  const _HistoryColumns({
    this.isHeader = false,
    required this.stage,
    required this.patient,
    required this.detail,
    required this.time,
    this.action,
  });

  final bool isHeader;
  final Widget stage;
  final Widget patient;
  final Widget detail;
  final Widget time;
  final Widget? action;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 680 ||
          MediaQuery.textScalerOf(context).scale(14) > 18) {
        if (isHeader) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(width: 90, child: stage),
                  patient,
                ],
              ),
              const SizedBox(height: 2),
              detail,
              Wrap(spacing: 12, runSpacing: 2, children: [time, ?action]),
            ],
          ),
        );
      }
      return Container(
        constraints: BoxConstraints(minHeight: isHeader ? 44 : 48),
        padding: const EdgeInsets.fromLTRB(15, 4, 14, 4),
        child: Row(
          children: [
            SizedBox(width: 178, child: time),
            const SizedBox(width: AppSpace.x12),
            Expanded(flex: 4, child: patient),
            const SizedBox(width: AppSpace.x12),
            if (action case final actionCell)
              SizedBox(width: 142, child: actionCell),
            Expanded(flex: 5, child: detail),
            const SizedBox(width: AppSpace.x12),
            SizedBox(width: 96, child: stage),
          ],
        ),
      );
    },
  );
}
