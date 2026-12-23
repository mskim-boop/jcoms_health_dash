import 'dart:async';

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/logic/alert_statistics.dart';
import 'package:rhc_monitor/logic/measurement_statistics.dart';
import 'package:rhc_monitor/logic/record_range.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/heart_correction.dart';
import 'package:rhc_monitor/models/vital_row.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/widgets/alert_history.dart';
import 'package:rhc_monitor/widgets/record_page.dart';
import 'package:rhc_monitor/widgets/statistics_page.dart';

DateTime _at(int hour, [int minute = 0, int second = 0]) =>
    DateTime(2024, 2, 29, hour, minute, second);

RecordRange _range(DateTime start, DateTime end) =>
    RecordRange.custom(start, end, now: DateTime(2027));

Bed _bed(String room) => Bed(
  room: room,
  bedNo: 1,
  name: '예시',
  age: '-',
  gender: '-',
  bloodType: '-',
  disease: '-',
  notes: '-',
);

VitalRow _row(DateTime time, double heart) =>
    VitalRow(recordedAt: time, heart: heart, resp: 18, fall: 0);

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> _mount(WidgetTester tester, Widget page) async {
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
  await tester.pumpAndSettle();
}

Future<void> _enterRange(WidgetTester tester, {String end = '10:00'}) async {
  final fields = find.byType(TextField);
  for (final (i, value) in ['2024.02.29', '09:00', '2024.02.29', end].indexed) {
    await tester.enterText(fields.at(i), value);
  }
  await _tap(tester, '적용');
}

void main() {
  testWidgets(
    'custom hub history uses current heart correction with raw log values',
    (tester) async {
      final bed = _bed('201');
      await _mount(
        tester,
        StatisticsPage(
          patient: bed,
          history: MeasurementHistory(
            [bed],
            (_) => [_row(_at(8, 55), 80)],
            heartCorrection: HeartCorrection.quarterSwing,
          ),
          loadHistory: (_, range, isCurrent) async => (
            rows: [_row(_at(8, 55), 80), _row(_at(9), 70)],
            step: 1,
            paged: false,
          ),
        ),
      );
      expect(find.text('80.0 bpm'), findsWidgets);
      await _tap(tester, '2024.02.29');
      await _enterRange(tester);
      expect(find.text('77.5 bpm'), findsWidgets);
      expect(find.text('(원본 70.0)'), findsOneWidget);
      expect(find.text('18.0 rpm'), findsWidgets);
      expect(find.text('(원본 80.0)'), findsNothing);
    },
  );

  testWidgets(
    'action journal heart values use the current display preference',
    (tester) async {
      final journal = [
        {
          'bed': '201-1',
          'patient': '예시',
          'reason': '심박 위험 55 BPM',
          'action': '조치완료',
          'time': _at(9).toIso8601String(),
        },
        {
          'bed': '201-1',
          'patient': '예시',
          'reason': '심박 주의 86.8 BPM',
          'heartRaw': 90.0,
          'heartMedian': 80.0,
          'action': '조치완료',
          'time': _at(10).toIso8601String(),
        },
      ];
      final history = AlertStatistics.fromMeasurements([], (_) => []);
      Widget view(HeartCorrection correction) => AlertHistory(
        history: history,
        journal: journal,
        heartCorrection: correction,
      );
      await _mount(tester, view(HeartCorrection.quarterSwing));
      await _tap(tester, '조치 기록');
      expect(find.text('심박 위험 55.0 BPM'), findsOneWidget);
      expect(find.text('심박 주의 82.5 BPM'), findsOneWidget);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: view(HeartCorrection.raw))),
      );
      await tester.pumpAndSettle();
      expect(find.text('심박 위험 55 BPM'), findsOneWidget);
      expect(find.text('심박 주의 90 BPM'), findsOneWidget);
    },
  );

  test('custom label, minute boundaries, now and whole-day presets', () {
    final start = DateTime(2026, 12, 22, 9);
    final end = DateTime(2026, 12, 22, 13, 30);
    final range = _range(start, end);
    expect(recordRangeLabel(range), '2026.12.22 09:00 ~ 2026.12.22 13:30');
    expect(
      range.contains(start.subtract(const Duration(microseconds: 1))),
      isFalse,
    );
    expect(range.contains(start), isTrue);
    expect(
      range.contains(end.add(const Duration(seconds: 59, milliseconds: 999))),
      isTrue,
    );
    expect(range.contains(end.add(const Duration(minutes: 1))), isFalse);
    final now = end.add(const Duration(seconds: 15));
    final partial = RecordRange.custom(start, end, now: now);
    expect(partial.lastInstant, now);
    expect(partial.contains(now.add(const Duration(microseconds: 1))), isFalse);
    expect(recordRangeLabel(RecordPeriod.day.range(start, end)!), '2026.12.22');
    expect(RecordPeriod.week.range(start, end)!.dayCount, 7);
    expect(RecordPeriod.month.range(start, end)!.dayCount, 30);
  });

  test('list, summary and trend use the same interval across midnight', () {
    final bed = _bed('201');
    final history = MeasurementHistory(
      [bed],
      (_) => [
        _row(_at(23, 54, 59), 121),
        _row(_at(23, 55), 70),
        _row(_at(24, 5, 59), 80),
        _row(_at(24, 6), 55),
      ],
    );
    final range = _range(_at(23, 55), _at(24, 5));
    final report = history.summarize(
      range,
      floor: 2,
      patientBedLabel: bed.label,
    );
    expect(report.readings.map((r) => r.heart), [80, 70]);
    expect(report.total.heart!.average, 75);
    expect(report.total.heart!.minimum, 70);
    expect(report.total.heart!.maximum, 80);
    expect(report.heartTrend.nonNulls, [70, 80]);
    expect(range.bucketStart(5), _at(24));
    expect(range.bucketCount, 11);
  });

  testWidgets(
    'picker validates typed input, supports calendar, time and presets',
    (tester) async {
      final bed = _bed('201');
      await _mount(
        tester,
        StatisticsPage(
          history: MeasurementHistory([bed], (_) => [_row(_at(9), 73)]),
          patient: bed,
        ),
      );
      await _tap(tester, '최근 기록일');
      await _tap(tester, '직접 선택');
      expect(find.text('조회 기간 선택'), findsOneWidget);
      await _enterRange(tester, end: '09:00');
      expect(find.textContaining('시작 시각보다'), findsOneWidget);
      await _enterRange(tester, end: '08:00');
      expect(find.textContaining('시작 시각보다'), findsOneWidget);
      await _enterRange(tester, end: '24:01');
      expect(find.textContaining('확인해 주세요'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(2), '2099.12.31');
      await tester.enterText(find.byType(TextField).at(3), '10:00');
      await _tap(tester, '적용');
      expect(find.textContaining('현재 시각 이후'), findsOneWidget);

      for (final label in ['오늘', '최근 1시간', '최근 24시간', '어제']) {
        await _tap(tester, label);
        expect(find.textContaining('현재 시각 이후'), findsNothing);
      }
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('23:59'), findsOneWidget);
      for (final tooltip in ['시작 날짜 선택', '종료 시간 선택']) {
        await tester.tap(find.byTooltip(tooltip));
        await tester.pumpAndSettle();
        final context = tester.element(find.text('확인').last);
        expect(Localizations.localeOf(context).languageCode, 'ko');
        expect(MediaQuery.alwaysUse24HourFormatOf(context), isTrue);
        await _tap(tester, '취소');
      }
      await _enterRange(tester);
      expect(find.text('2024.02.29 09:00 ~ 2024.02.29 10:00'), findsOneWidget);
      await _tap(tester, '직접 선택');
      await _tap(tester, '최근 7일');
      await _tap(tester, '2024.02.23 ~ 2024.02.29');
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        '09:00',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).at(3)).controller!.text,
        '10:00',
      );
      await _tap(tester, '취소');
      expect(find.text('최근 7일'), findsOneWidget);
    },
  );

  testWidgets(
    'live custom history retries and discards late results after a preset change',
    (tester) async {
      final bed = _bed('201');
      final latePage = Completer<HubHistory>();
      var requests = 0;
      await _mount(
        tester,
        StatisticsPage(
          patient: bed,
          history: MeasurementHistory([bed], (_) => [_row(_at(8), 85)]),
          loadHistory: (_, range, isCurrent) async {
            requests++;
            if (requests == 1) throw StateError('조회 실패');
            if (requests == 2) {
              return (rows: [_row(_at(9), 73)], step: 60, paged: true);
            }
            return latePage.future;
          },
        ),
      );
      await _tap(tester, '2024.02.29');
      await _enterRange(tester);
      expect(find.text('85.0 bpm'), findsNothing);
      await _tap(tester, '다시 시도');
      expect(find.text('73.0 bpm'), findsWidgets);
      expect(find.textContaining('나누어'), findsOneWidget);
      await _tap(tester, '2024.02.29 09:00 ~ 2024.02.29 10:00');
      await tester.tap(find.text('적용'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(find.text('직접 선택'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await _tap(tester, '최근 기록일');
      latePage.complete((rows: [_row(_at(9), 61)], step: 1, paged: false));
      await tester.pumpAndSettle();
      expect(find.text('85.0 bpm'), findsWidgets);
      expect(find.text('61.0 bpm'), findsNothing);
    },
  );

  testWidgets(
    'measurement alerts and journal combine time, floor and severity',
    (tester) async {
      final beds = [_bed('201'), _bed('301')];
      final history = AlertStatistics.fromMeasurements(
        beds,
        (_) => [
          _row(_at(8), 51),
          _row(_at(8, 59), 74),
          _row(_at(9), 52),
          _row(_at(9, 15), 65),
          _row(_at(10, 1), 53),
        ],
      );
      await _mount(
        tester,
        AlertHistory(
          history: history,
          journal: [
            for (final bed in beds)
              for (final minute in [0, 1])
                {
                  'bed': bed.label,
                  'patient': '예시',
                  'reason': '심박 위험 52 BPM',
                  'action': '조치완료',
                  'time': _at(10, minute, 59).toUtc().toIso8601String(),
                },
            {
              'bed': '201-1',
              'reason': '심박 주의',
              'time': _at(9).toIso8601String(),
            },
            {'bed': '201-1', 'reason': '심박 위험', 'time': 'invalid'},
          ],
        ),
      );
      await _tap(tester, '전체 층');
      await _tap(tester, '2층');
      await _tap(tester, '전체 단계');
      await _tap(tester, '위험');
      await _tap(tester, '2024.02.29');
      await _enterRange(tester);
      expect(find.text('총 1건'), findsOneWidget);
      expect(find.text('심박 52 BPM'), findsOneWidget);
      await _tap(tester, '조치 기록');
      expect(find.text('총 1건'), findsOneWidget);
      expect(find.text('2024.02.29 10:00:59'), findsOneWidget);
      expect(find.text('201-1호 · 예시'), findsOneWidget);
      await _tap(tester, '측정 경보');
      expect(find.text('2024.02.29 09:00 ~ 2024.02.29 10:00'), findsOneWidget);
    },
  );
}
