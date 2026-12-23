import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/logic/alert_statistics.dart';
import 'package:rhc_monitor/logic/measurement_statistics.dart';
import 'package:rhc_monitor/logic/record_range.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/heart_correction.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/models/vital_level.dart';
import 'package:rhc_monitor/models/vital_row.dart';
import 'package:rhc_monitor/widgets/dashboard_bed.dart';

const correction = HeartCorrection.quarterSwing;

void main() {
  final bed = Bed(
    room: '201',
    bedNo: 1,
    name: '예시 환자',
    age: '-',
    gender: '-',
    bloodType: '-',
    disease: '-',
    notes: '-',
  );
  final time = DateTime(2026, 8, 11, 8);

  test(
    'heart correction follows the median formula and preserves missing readings',
    () {
      for (final (raw, corrected) in [
        (70.0, 77.5),
        (80.0, 80.0),
        (90.0, 82.5),
      ]) {
        expect(
          heartRateForDisplay(raw, correction, median: 80),
          closeTo(corrected, 1e-10),
        );
        expect(heartRateForDisplay(raw, HeartCorrection.raw, median: 80), raw);
        expect(heartRateForDisplay(raw, correction), raw);
      }
      for (final mode in HeartCorrection.values) {
        for (final raw in [null, 0.0, double.nan]) {
          expect(heartRateForDisplay(raw, mode).isNaN, isTrue);
        }
      }
    },
  );

  test('sliding raw median includes exactly the preceding ten minutes', () {
    final window = HeartMedianWindow();
    expect(window.observe(time, 70), isNull);
    expect(window.observe(time, 90), isNull); // same time is excluded
    expect(window.observe(time.add(const Duration(minutes: 5)), 100), 80);
    expect(window.observe(time.add(const Duration(seconds: 500)), 0), 90);
    expect(
      window.observe(time.add(const Duration(seconds: 550)), double.nan),
      90,
    );
    expect(window.medianBefore(time.add(const Duration(minutes: 10))), 90);
    expect(
      window.medianBefore(time.add(const Duration(minutes: 10, seconds: 1))),
      100,
    );
    expect(window.medianBefore(time.add(const Duration(minutes: 20))), isNull);
    expect(window.isEmpty, isTrue);
  });

  test('each ratio keeps that share of the swing; 100% is the raw value', () {
    final expected = {
      HeartCorrection.quarterSwing: 82.5,
      HeartCorrection.halfSwing: 85.0,
      HeartCorrection.threeQuarterSwing: 87.5,
      HeartCorrection.raw: 90.0,
    };
    expect(HeartCorrection.values.toSet(), expected.keys.toSet());
    for (final MapEntry(key: mode, value: shown) in expected.entries) {
      expect(heartRateForDisplay(90, mode, median: 80), closeTo(shown, 1e-10));
      expect(heartRateForDisplay(90, mode), 90);
      expect(mode.corrected, mode != HeartCorrection.raw);
    }
    // Earlier dashboards saved only 'raw' or 'quarterSwing'.
    expect(
      HeartCorrection.fromName('quarterSwing'),
      HeartCorrection.quarterSwing,
    );
    expect(HeartCorrection.fromName('raw'), HeartCorrection.raw);
    expect(HeartCorrection.fromName('unknown'), HeartCorrection.raw);
    expect(HeartCorrection.fromName(null), HeartCorrection.raw);
  });

  test('settings serialize every mode and default legacy settings to raw', () {
    for (final mode in HeartCorrection.values) {
      final settings = MonitorSettings(heartCorrection: mode);
      expect(MonitorSettings.fromJson(settings.toJson()).heartCorrection, mode);
      expect(settings.copyWith(fullscreen: true).heartCorrection, mode);
    }
    final legacy = MonitorSettings().toJson()..remove('heartCorrection');
    expect(
      MonitorSettings.fromJson(legacy).heartCorrection,
      HeartCorrection.raw,
    );
  });

  test(
    'bed alerts and measurement alert history classify the displayed heart',
    () {
      final baseline = VitalRow(
        recordedAt: time.subtract(const Duration(minutes: 1)),
        heart: 80,
        resp: 18,
        fall: 0,
      );
      final row = VitalRow(recordedAt: time, heart: 55, resp: 27, fall: 0);

      final raw = DashboardBed(bed, row, MonitorSettings());
      final adjusted = DashboardBed(
        bed,
        row.withHeartMedian(80),
        MonitorSettings(heartCorrection: correction),
      );
      expect(raw.heart, VitalLevel.red);
      expect(adjusted.heart, VitalLevel.green);
      expect(adjusted.breath, raw.breath);
      expect(adjusted.reasons, ['호흡 주의 27 RPM']);
      expect(
        DashboardBed(
          bed,
          const VitalRow(heart: 0, resp: 18, fall: 0),
          MonitorSettings(heartCorrection: correction),
        ).heart,
        VitalLevel.gray,
      );

      final rawEvents = AlertStatistics.fromMeasurements([
        bed,
      ], (_) => [row]).events;
      expect(
        rawEvents
            .where((event) => event.metric == AlertMetric.heart)
            .single
            .value,
        55,
      );
      final adjustedEvents = AlertStatistics.fromMeasurements(
        [bed],
        (_) => [baseline, row],
        heartCorrection: correction,
      ).events;
      expect(adjustedEvents.single.metric, AlertMetric.respiration);
      expect(adjustedEvents.single.value, 27);

      final highHeart = VitalRow(
        recordedAt: time,
        heart: 110,
        resp: 18,
        fall: 0,
      );
      final correctedAlert = AlertStatistics.fromMeasurements(
        [bed],
        (_) => [baseline, highHeart],
        heartCorrection: correction,
      ).events.single;
      expect(correctedAlert.level, VitalLevel.orange);
      expect(correctedAlert.value, closeTo(87.5, 1e-10));
    },
  );

  test(
    'measurement summaries, trends and rows use the same correction without mutating raw data',
    () {
      final rows = [
        VitalRow(recordedAt: time, heart: 70, resp: 18, fall: 0),
        VitalRow(
          recordedAt: time.add(const Duration(minutes: 1)),
          heart: 90,
          resp: 20,
          fall: 0,
        ),
        VitalRow(
          recordedAt: time.add(const Duration(minutes: 2)),
          heart: 0,
          resp: 19,
          fall: 0,
        ),
      ];
      final range = RecordRange.custom(
        time,
        rows.last.recordedAt!,
        now: DateTime(2027),
      );
      final report = MeasurementHistory(
        [bed],
        (_) => rows,
        heartCorrection: correction,
      ).summarize(range, floor: 2, patientBedLabel: bed.label);
      expect(report.total.sampleCount, 2);
      expect(report.total.heart!.average, closeTo(72.5, 1e-10));
      expect(report.total.heart!.minimum, closeTo(70, 1e-10));
      expect(report.total.heart!.maximum, closeTo(75, 1e-10));
      expect(report.total.breath!.average, 19);
      expect(report.heartTrend.nonNulls, [
        closeTo(70, 1e-10),
        closeTo(75, 1e-10),
      ]);
      expect(report.readings.map((row) => row.rawHeart), [null, 90, 70]);
      expect(report.readings.first.heart.isNaN, isTrue);
      expect(rows.map((row) => row.heart), [70, 90, 0]);
      final raw = MeasurementHistory([
        bed,
      ], (_) => rows).summarize(range, floor: 2, patientBedLabel: bed.label);
      expect(raw.total.heart!.average, 80);
      expect(raw.readings.every((row) => row.rawHeart == null), isTrue);
    },
  );
}
