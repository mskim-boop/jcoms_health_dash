import 'dart:math' as math;

import '../models/bed.dart';
import '../models/heart_correction.dart';
import '../models/vital_row.dart';
import 'record_range.dart';
import 'vital_status.dart';

class MeasurementHistory {
  MeasurementHistory(
    Iterable<Bed> beds,
    List<VitalRow> Function(String bedLabel) rowsOf, {
    this.heartCorrection = HeartCorrection.raw,
  }) {
    for (final bed in beds) {
      if (bed.isVacant) continue;
      final rows =
          rowsOf(bed.label).where((row) => row.recordedAt != null).toList()
            ..sort((a, b) => a.recordedAt!.compareTo(b.recordedAt!));
      DateTime? first;
      DateTime? last;
      for (final row in rows) {
        final time = row.recordedAt?.toLocal();
        if (time == null) continue;
        if (first == null || time.isBefore(first)) first = time;
        if (last == null || time.isAfter(last)) last = time;
      }
      _sources[bed.label] = (bed: bed, rows: rows, first: first, last: last);
      if (first != null &&
          (_firstRecordedAt == null || first.isBefore(_firstRecordedAt!))) {
        _firstRecordedAt = first;
      }
      if (last != null &&
          (_lastRecordedAt == null || last.isAfter(_lastRecordedAt!))) {
        _lastRecordedAt = last;
      }
    }
  }

  final HeartCorrection heartCorrection;

  final _sources =
      <
        String,
        ({Bed bed, List<VitalRow> rows, DateTime? first, DateTime? last})
      >{};
  DateTime? _firstRecordedAt;
  DateTime? _lastRecordedAt;

  DateTime? get firstRecordedAt => _firstRecordedAt;
  DateTime? get lastRecordedAt => _lastRecordedAt;

  List<Bed> patientsForFloor(int floor) {
    final patients = [
      for (final source in _sources.values)
        if (source.bed.patientId != null &&
            (floor == 0 || source.bed.floor == floor))
          source.bed,
    ];
    return patients..sort((a, b) {
      final idOrder = a.patientId!.compareTo(b.patientId!);
      return idOrder != 0 ? idOrder : a.label.compareTo(b.label);
    });
  }

  RecordRange? patientRange(RecordPeriod period, String bedLabel) {
    final source = _sources[bedLabel];
    if (source == null) return null;
    final range = period.range(source.first, source.last);
    if (range == null || !range.isSingleDay) return range;

    int? firstMinute;
    int? lastMinute;
    for (final row in source.rows) {
      final time = row.recordedAt?.toLocal();
      if (time == null ||
          !range.contains(time) ||
          VitalStatus.isAbsent(row.fall)) {
        continue;
      }
      final minute = RecordRange.minuteOfDay(time);
      firstMinute = firstMinute == null
          ? minute
          : math.min(firstMinute, minute);
      lastMinute = lastMinute == null ? minute : math.max(lastMinute, minute);
    }
    if (firstMinute == null || lastMinute == null) return range;
    final span = lastMinute - firstMinute + 1;
    return RecordRange(
      range.start,
      range.end,
      firstMinute: firstMinute,
      lastMinute: lastMinute,
      minutesPerBucket: RecordRange.bucketMinutes(span),
    );
  }

  MeasurementReport summarize(
    RecordRange? range, {
    required int floor,
    String? patientBedLabel,
  }) {
    final total = _MeasurementAccumulator();
    final byFloor = <int, _MeasurementAccumulator>{};
    final readings = <MeasurementReading>[];
    final buckets = List.generate(
      range?.bucketCount ?? 0,
      (_) => (heart: _MetricAccumulator(), breath: _MetricAccumulator()),
    );
    if (range != null) {
      final patient = _sources[patientBedLabel];
      final sources = patientBedLabel == null ? _sources.values : [?patient];
      for (final source in sources) {
        final bed = source.bed;
        if (floor != 0 && bed.floor != floor) continue;
        for (final row in withHeartMedians(source.rows)) {
          final time = row.recordedAt?.toLocal();
          if (time == null ||
              !range.contains(time) ||
              VitalStatus.isAbsent(row.fall)) {
            continue;
          }
          final heart = heartRateForDisplay(
            row.heart,
            heartCorrection,
            median: row.heartMedian,
          );
          if (patientBedLabel != null) {
            readings.add((
              recordedAt: time,
              heart: heart,
              rawHeart:
                  heartCorrection == HeartCorrection.quarterSwing &&
                      heart.isFinite
                  ? row.heart
                  : null,
              breath: row.resp,
            ));
          }
          total.add(bed, heart, row.resp);
          byFloor
              .putIfAbsent(bed.floor, _MeasurementAccumulator.new)
              .add(bed, heart, row.resp);
          final bucket = buckets[range.bucketIndex(time)];
          bucket.heart.add(heart);
          bucket.breath.add(row.resp);
        }
      }
    }
    final floors = byFloor.keys.toList()..sort();
    readings.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return MeasurementReport(
      total: total.summary,
      readings: readings,
      floors: {for (final floor in floors) floor: byFloor[floor]!.summary},
      heartTrend: [for (final bucket in buckets) bucket.heart.summary?.average],
      breathTrend: [
        for (final bucket in buckets) bucket.breath.summary?.average,
      ],
    );
  }
}

typedef MeasurementReading = ({
  DateTime recordedAt,
  double heart,
  double? rawHeart,
  double breath,
});

class MeasurementReport {
  const MeasurementReport({
    required this.total,
    required this.floors,
    required this.heartTrend,
    required this.breathTrend,
    required this.readings,
  });

  final MeasurementSummary total;
  final Map<int, MeasurementSummary> floors;
  final List<double?> heartTrend;
  final List<double?> breathTrend;
  final List<MeasurementReading> readings;
}

class MeasurementSummary {
  const MeasurementSummary({
    required this.sampleCount,
    required this.bedCount,
    required this.heart,
    required this.breath,
  });

  final int sampleCount;
  final int bedCount;
  final MetricSummary? heart;
  final MetricSummary? breath;
}

class MetricSummary {
  const MetricSummary(this.average, this.minimum, this.maximum);

  final double average;
  final double minimum;
  final double maximum;
}

class _MeasurementAccumulator {
  final _beds = <String>{};
  final _heart = _MetricAccumulator();
  final _breath = _MetricAccumulator();

  void add(Bed bed, double heart, double breath) {
    _beds.add(bed.label);
    _heart.add(heart);
    _breath.add(breath);
  }

  MeasurementSummary get summary => MeasurementSummary(
    sampleCount: _heart.count,
    bedCount: _beds.length,
    heart: _heart.summary,
    breath: _breath.summary,
  );
}

class _MetricAccumulator {
  int count = 0;
  double _sum = 0;
  double _min = double.infinity;
  double _max = double.negativeInfinity;

  void add(double value) {
    // Live rows before the first heart/breath estimate carry NaN.
    if (!value.isFinite) {
      return;
    }
    count++;
    _sum += value;
    _min = math.min(_min, value);
    _max = math.max(_max, value);
  }

  MetricSummary? get summary =>
      count == 0 ? null : MetricSummary(_sum / count, _min, _max);
}
