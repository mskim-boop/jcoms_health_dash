import '../models/bed.dart';
import '../models/heart_correction.dart';
import '../models/monitor_settings.dart';
import '../models/vital_level.dart';
import '../models/vital_row.dart';
import 'vital_status.dart';

enum AlertMetric {
  heart('심박동', 'bpm'),
  respiration('호흡', 'rpm'),
  fall('낙상', '');

  const AlertMetric(this.label, this.unit);

  final String label;
  final String unit;
}

class AlertEvent {
  const AlertEvent({
    required this.recordedAt,
    required this.bed,
    required this.metric,
    required this.level,
    required this.value,
  });

  final DateTime recordedAt;
  final Bed bed;
  final AlertMetric metric;
  final VitalLevel level;
  final double value;
}

class AlertStatistics {
  const AlertStatistics._(
    this.events,
    this.firstRecordedAt,
    this.lastRecordedAt,
  );

  final List<AlertEvent> events;
  final DateTime? firstRecordedAt;
  final DateTime? lastRecordedAt;

  factory AlertStatistics.fromMeasurements(
    Iterable<Bed> beds,
    List<VitalRow> Function(String bedLabel) rowsOf, {
    VitalRange heart = VitalRange.heartDefault,
    HeartCorrection heartCorrection = HeartCorrection.raw,
    VitalRange breath = VitalRange.breathDefault,
  }) {
    final events = <AlertEvent>[];
    DateTime? earliest;
    DateTime? latest;

    for (final bed in beds) {
      if (bed.isVacant) continue;

      final rows =
          rowsOf(bed.label).where((row) => row.recordedAt != null).toList()
            ..sort((a, b) => a.recordedAt!.compareTo(b.recordedAt!));
      final previousLevels = <AlertMetric, VitalLevel>{};

      for (final row in withHeartMedians(rows)) {
        final time = row.recordedAt!.toLocal();
        if (earliest == null || time.isBefore(earliest)) earliest = time;
        if (latest == null || time.isAfter(latest)) latest = time;

        if (VitalStatus.isAbsent(row.fall)) {
          previousLevels.clear();
          continue;
        }

        final heartValue = heartRateForDisplay(
          row.heart,
          heartCorrection,
          median: row.heartMedian,
        );
        for (final metric in AlertMetric.values) {
          final (value, level) = switch (metric) {
            AlertMetric.heart => (
              heartValue,
              VitalStatus.heartLevel(heartValue, heart),
            ),
            AlertMetric.respiration => (
              row.resp,
              VitalStatus.respLevel(row.resp, breath),
            ),
            AlertMetric.fall => (row.fall, VitalStatus.fallLevel(row.fall)),
          };
          if (previousLevels[metric] != level &&
              (level == VitalLevel.orange || level == VitalLevel.red)) {
            events.add(
              AlertEvent(
                recordedAt: time,
                bed: bed,
                metric: metric,
                level: level,
                value: value,
              ),
            );
          }
          previousLevels[metric] = level;
        }
      }
    }

    events.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return AlertStatistics._(List.unmodifiable(events), earliest, latest);
  }
}
