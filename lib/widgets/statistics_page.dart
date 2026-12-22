import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../logic/measurement_statistics.dart';
import '../logic/record_range.dart';
import '../services/hub_client.dart';
import '../theme/app_theme.dart';
import '../models/bed.dart';
import 'record_page.dart';

final _metricFormat = NumberFormat('0.0', 'ko_KR');
final _hourFormat = DateFormat('HH:mm');
final _dayFormat = DateFormat('M/d');

String _measurement(double? value, String unit) =>
    value == null ? '—' : '${_metricFormat.format(value)} $unit';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({
    super.key,
    required this.history,
    required this.patient,
    this.loadHistory,
  });

  final MeasurementHistory history;
  final Bed patient;
  final Future<HubHistory> Function(
    Bed,
    RecordRange,
    bool Function() isCurrent,
  )?
  loadHistory;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  RecordPeriod _period = RecordPeriod.day;
  RecordRange? _custom;
  MeasurementHistory? _snapshot;
  String? _notice;
  bool _loading = false;
  bool _failed = false;

  Future<void> _select(RecordPeriod period, [RecordRange? custom]) async {
    final load = widget.loadHistory;
    setState(() {
      _period = period;
      if (custom != null) _custom = custom;
      _snapshot = null;
      _notice = null;
      _failed = false;
      _loading = custom != null && load != null;
    });
    if (custom == null || load == null) return;
    final bed = widget.patient;
    bool isCurrent() =>
        mounted && _period == RecordPeriod.custom && custom == _custom;
    try {
      final result = await load(bed, custom, isCurrent);
      if (!isCurrent()) return;
      setState(() {
        _snapshot = MeasurementHistory(
          [bed],
          (_) => result.rows,
          heartCorrection: widget.history.heartCorrection,
        );
        _notice = [
          if (result.step == 60) '1분 평균값을 기준으로 집계합니다.',
          if (result.paged) '허브 조회 한도에 맞춰 전체 기간을 나누어 불러왔습니다.',
        ].join(' ');
        _loading = false;
      });
    } catch (_) {
      if (!isCurrent()) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final patient = widget.patient;
    final history = _snapshot ?? widget.history;
    final range = _period == RecordPeriod.custom
        ? _custom
        : history.patientRange(_period, patient.label);
    return RecordPage(
      title: '${patient.label} · 베드 통계',
      recordHint: '시간이 기록된 배정 베드의 측정값을 집계합니다. 환자 부재 구간은 제외합니다.',
      children: [
        RecordFilters(
          period: _period,
          range: range,
          lastCustom: _custom,
          onPeriodChanged: _select,
          onCustomRange: (range) => _select(RecordPeriod.custom, range),
          extraFilter: Text(
            [
              patient.isVacant ? '미배정' : patient.name,
              if (patient.patientId case final String id) 'ID $id',
            ].join(' · '),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 16),
        if (_loading)
          const LinearProgressIndicator(semanticsLabel: '측정 기록 조회 중')
        else if (_failed)
          RecordCard(
            child: Column(
              children: [
                const Text('허브에서 측정 기록을 불러오지 못했습니다.'),
                TextButton(
                  onPressed: () => _select(RecordPeriod.custom, _custom),
                  child: const Text('다시 시도'),
                ),
              ],
            ),
          )
        else ...[
          if (_notice?.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_notice!, style: recordSecondaryStyle),
            ),
          ..._results(history, range),
        ],
      ],
    );
  }

  List<Widget> _results(MeasurementHistory history, RecordRange? range) {
    final patient = widget.patient;
    final report = history.summarize(
      range,
      floor: patient.floor,
      patientBedLabel: patient.label,
    );
    final total = report.total;

    return [
      RecordGrid(
        columns: 4,
        minWidth: 200,
        children: [
          RecordSummaryCard(
            '유효 측정',
            '${recordCountFormat.format(total.sampleCount)} 건',
            Icons.monitor_heart_outlined,
            AppColors.rowSelectedBg,
          ),
          RecordSummaryCard(
            '측정 베드',
            '${recordCountFormat.format(total.bedCount)} 개',
            Icons.bed_outlined,
            AppColors.floorBtnSelected,
          ),
          RecordSummaryCard(
            '평균 심박동',
            _measurement(total.heart?.average, 'bpm'),
            Icons.favorite_border_rounded,
            AppColors.statusRed,
          ),
          RecordSummaryCard(
            '평균 호흡',
            _measurement(total.breath?.average, 'rpm'),
            Icons.air_rounded,
            AppColors.floorBtnSelected,
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (range != null && (total.heart != null || total.breath != null)) ...[
        RecordGrid(
          columns: 2,
          minWidth: 360,
          children: [
            if (total.heart != null)
              _TrendCard(
                title: '평균 심박동 추이',
                summary: total.heart!,
                values: report.heartTrend,
                range: range,
                unit: 'bpm',
                color: AppColors.statusRed,
                step: 30,
              ),
            if (total.breath != null)
              _TrendCard(
                title: '평균 호흡 추이',
                summary: total.breath!,
                values: report.breathTrend,
                range: range,
                unit: 'rpm',
                color: AppColors.floorBtnSelected,
                step: 10,
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      _PatientReadings(
        key: ValueKey((_period, _custom)),
        label: patient.label,
        readings: report.readings,
      ),
    ];
  }
}

class _PatientReadings extends StatefulWidget {
  const _PatientReadings({
    super.key,
    required this.label,
    required this.readings,
  });

  final String label;
  final List<MeasurementReading> readings;

  @override
  State<_PatientReadings> createState() => _PatientReadingsState();
}

class _PatientReadingsState extends State<_PatientReadings> {
  static const _pageSize = 12;
  static final _timestamp = DateFormat('yyyy.MM.dd HH:mm:ss');
  static final _timestampMillis = DateFormat('yyyy.MM.dd HH:mm:ss.SSS');
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final readings = widget.readings;
    final pageCount = (readings.length / _pageSize).ceil();
    final page = _page.clamp(0, pageCount > 0 ? pageCount - 1 : 0);

    return RecordCard(
      title: '환자별 측정 기록',
      trailing: Text(
        '${widget.label}  ·  총 ${recordCountFormat.format(readings.length)}건',
        style: recordSecondaryStyle,
      ),
      child: readings.isEmpty
          ? const RecordEmpty(message: '선택한 기간에 기록된 측정값이 없습니다.')
          : Column(
              children: [
                RecordTable(
                  columns: const ['측정 시각', '심박동', '호흡'],
                  firstColumnFlex: 1.8,
                  rows: readings
                      .skip(page * _pageSize)
                      .take(_pageSize)
                      .map(
                        (reading) => [
                          Text(
                            (reading.recordedAt.millisecond == 0
                                    ? _timestamp
                                    : _timestampMillis)
                                .format(reading.recordedAt),
                          ),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 4,
                            children: [
                              Text(
                                reading.heart.isFinite
                                    ? _measurement(reading.heart, 'bpm')
                                    : '— bpm',
                              ),
                              if (reading.rawHeart case final raw?)
                                Text(
                                  '(원본 ${_metricFormat.format(raw)})',
                                  style: recordSecondaryStyle,
                                ),
                            ],
                          ),
                          Text(
                            reading.breath.isFinite
                                ? _measurement(reading.breath, 'rpm')
                                : '— rpm',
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
    );
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({
    required this.title,
    required this.summary,
    required this.values,
    required this.range,
    required this.unit,
    required this.color,
    required this.step,
  });

  final String title;
  final MetricSummary summary;
  final List<double?> values;
  final RecordRange range;
  final String unit;
  final Color color;
  final double step;

  @override
  Widget build(BuildContext context) {
    final labelFormat = range.useTimeAxis ? _hourFormat : _dayFormat;
    final stepMinutes = range.minutesPerBucket;
    final bucketLabel = !range.useTimeAxis
        ? '${range.daysPerBucket}일'
        : stepMinutes % 60 == 0
        ? '${stepMinutes ~/ 60}시간'
        : '$stepMinutes분';
    final spots = <FlSpot>[];
    var min = 0.0;
    var max = step * 4;
    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      if (value == null) {
        spots.add(FlSpot.nullSpot);
      } else {
        spots.add(FlSpot(i.toDouble(), value));
        min = math.min(min, (value / step).floor() * step);
        max = math.max(max, (value / step).ceil() * step);
      }
    }
    const hiddenAxis = AxisTitles(sideTitles: SideTitles(showTitles: false));
    return RecordCard(
      title: title,
      trailing: Text(
        '최소 ${_measurement(summary.minimum, unit)}  ·  최대 ${_measurement(summary.maximum, unit)}',
        style: recordSecondaryStyle,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SizedBox(
            height: 175,
            child: LineChart(
              LineChartData(
                minX: 0,
                maxX: math.max(1, values.length - 1).toDouble(),
                minY: min,
                maxY: max,
                gridData: FlGridData(
                  drawVerticalLine: false,
                  horizontalInterval: step,
                  getDrawingHorizontalLine: (_) =>
                      const FlLine(color: AppColors.cardBorder),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: hiddenAxis,
                  rightTitles: hiddenAxis,
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 35,
                      interval: step,
                      getTitlesWidget: (value, _) => Text(
                        value.toStringAsFixed(0),
                        style: recordSecondaryStyle,
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 24,
                      interval: 1,
                      getTitlesWidget: (value, _) {
                        final index = value.toInt();
                        if (index >= values.length ||
                            (values.length > 7 && index.isOdd)) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
                            labelFormat.format(range.bucketStart(index)),
                            style: recordSecondaryStyle,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    color: color,
                    barWidth: 2,
                    isStrokeCapRound: true,
                  ),
                ],
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipItems: (spots) => [
                      for (final spot in spots)
                        LineTooltipItem(
                          '${labelFormat.format(range.bucketStart(spot.x.toInt()))}\n${_measurement(spot.y, unit)}',
                          const TextStyle(color: Colors.white, fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ),
              duration: Duration.zero,
            ),
          ),
          Text('$bucketLabel 단위 평균 · $unit', style: recordSecondaryStyle),
        ],
      ),
    );
  }
}
