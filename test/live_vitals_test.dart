import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/heart_correction.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/models/vital_level.dart';
import 'package:rhc_monitor/models/vital_row.dart';
import 'package:rhc_monitor/services/live_vital_service.dart';
import 'package:rhc_monitor/widgets/dashboard_bed.dart';

Map<String, dynamic> hubRow({
  String label = '302-1',
  bool online = true,
  String? presence = '재실',
  double? heart = 72.4,
  double? breath = 15.2,
  bool fall = false,
  String ts = '2026-12-07 16:40:00',
}) => {
  'serial': 'JCC-2026-0001',
  'label': label,
  'online': online,
  'ts': online ? ts : null,
  'presence': online ? presence : null,
  'heart': heart,
  'breath': breath,
  'fall': fall,
};

DashboardBed card(VitalRow? row) => DashboardBed(
  Bed(
    room: '302',
    bedNo: 1,
    name: '예시 환자',
    age: '80',
    gender: '여',
    bloodType: '-',
    disease: '-',
    notes: '-',
  ),
  row,
  MonitorSettings(),
);

void main() {
  group('hub row mapping', () {
    test('occupied with values is judged by the configured ranges', () {
      final row = LiveVitalService.rowFromHub(hubRow())!;
      expect(row.heart, 72.4);
      expect(row.resp, 15.2);
      expect(row.recordedAt, DateTime(2026, 12, 7, 16, 40));
      expect(card(row).status, BedCondition.normal);
    });

    test('fall suspected is danger even in an empty room', () {
      final row = LiveVitalService.rowFromHub(
        hubRow(presence: '공실', heart: null, breath: null, fall: true),
      )!;
      final bed = card(row);
      expect(bed.status, BedCondition.danger);
      expect(bed.fall, VitalLevel.red);
      expect(bed.heart, VitalLevel.gray);
      expect(bed.reasons, contains('낙상 의심'));
    });

    test('empty room is absent', () {
      final row = LiveVitalService.rowFromHub(
        hubRow(presence: '공실', heart: null, breath: null),
      );
      expect(card(row).status, BedCondition.absent);
    });

    test('pending, offline and missing vitals never raise an alarm', () {
      expect(LiveVitalService.rowFromHub(hubRow(presence: '판정중')), isNull);
      expect(LiveVitalService.rowFromHub(hubRow(online: false)), isNull);
      expect(card(null).status, BedCondition.pending);
      final warmingUp = card(
        LiveVitalService.rowFromHub(hubRow(heart: null, breath: null)),
      );
      expect(warmingUp.heart, VitalLevel.gray);
      expect(warmingUp.breath, VitalLevel.gray);
      expect(warmingUp.status, BedCondition.normal);
      expect(warmingUp.needsAttention, isFalse);
    });
  });

  group('live service', () {
    late HttpServer server;
    late List<Map<String, dynamic>> payload;
    late List<Map<String, dynamic>> history;
    late int historyCalls;
    Map<String, String>? historyQuery;
    late List<Map<String, String>> historyQueries;

    setUp(() async {
      payload = [hubRow()];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      historyCalls = 0;
      history = [];
      historyQueries = [];
      server.listen((request) {
        final path = request.uri.path;
        if (path == '/api/history') {
          historyCalls++;
          historyQuery = request.uri.queryParameters;
          historyQueries.add(historyQuery!);
        }
        request.response
          ..statusCode = path == '/api/live' || path == '/api/history'
              ? 200
              : 404
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode(
              path == '/api/history'
                  ? {'serial': 'x', 'rows': history}
                  : payload,
            ),
          );
        request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('live seconds are kept as one averaged row per minute', () async {
      final live = LiveVitalService('http://127.0.0.1:${server.port}');
      await live.refresh();
      await live.refresh(); // same timestamp: counted once
      payload = [hubRow(ts: '2026-12-07 16:40:30', heart: 74.0, breath: null)];
      await live.refresh();
      expect(live.error, isNull);
      expect(live.current('302-1', 0)!.heart, 74.0);
      expect(live.rowsOf('302-1'), isEmpty); // the minute is not finished
      payload = [hubRow(ts: '2026-12-07 16:41:00', heart: 80.0)];
      await live.refresh();
      final minute = live.rowsOf('302-1').single;
      expect(minute.recordedAt, DateTime(2026, 12, 7, 16, 40));
      expect(minute.heart, closeTo(73.2, 1e-9)); // (72.4 + 74.0) / 2
      expect(minute.resp, 15.2); // the missing breath value is skipped
      payload = [hubRow(online: false)];
      await live.refresh();
      expect(live.current('302-1', 0), isNull);
      live.close();
    });

    test('database history is loaded once per bed', () async {
      history = [
        {
          'ts': '2026-12-06 09:00:00',
          'presence': '재실',
          'heart': 70.0,
          'breath': 14.0,
          'fall': 0,
        },
        {
          'ts': '2026-12-06 09:01:00',
          'presence': '공실',
          'heart': null,
          'breath': null,
          'fall': 1,
        },
        {
          'ts': '2026-12-06 09:02:00',
          'presence': '판정중',
          'heart': null,
          'breath': null,
          'fall': 0,
        },
      ];
      final live = LiveVitalService('http://127.0.0.1:${server.port}');
      await live.refresh();
      await live.refresh();
      expect(historyCalls, 2);
      expect(historyQuery!['step'], '60');
      expect(historyQuery!['label'], '302-1');
      final rows = live.rowsOf('302-1');
      expect(rows.map((r) => r.fall), [LiveFall.normal, LiveFall.suspected]);
      expect(rows.first.heart, 70.0);
      live.close();
    });

    test('live seeds each bed once and rolls raw readings forward', () async {
      final live = LiveVitalService('http://127.0.0.1:${server.port}');
      addTearDown(live.close);
      history = [
        hubRow(ts: '2026-12-07 16:30:00', heart: 80),
        hubRow(ts: '2026-12-07 16:39:59', heart: 80),
        hubRow(ts: '2026-12-07 16:40:00', heart: 110),
      ];
      payload = [hubRow(heart: 70)];
      await live.refresh();
      await live.refresh(); // duplicate value is not counted again
      final first = live.current('302-1', 0)!;
      expect(first.heartMedian, 80);
      expect(
        heartRateForDisplay(
          first.heart,
          HeartCorrection.quarterSwing,
          median: first.heartMedian,
        ),
        77.5,
      );
      expect(historyQueries.where((q) => q['step'] == '1'), hasLength(1));
      expect(historyQueries.first['from'], '2026-12-07 16:30:00');
      expect(historyQueries.first['to'], '2026-12-07 16:40:00');
      // A different bed with no earlier readings starts with its own raw value.
      history = [];
      payload.add(hubRow(label: '302-2', heart: 110));
      await live.refresh();
      expect(live.current('302-2', 0)!.heartMedian, isNull);
      expect(
        historyQueries.where((q) => q['step'] == '1' && q['label'] == '302-2'),
        hasLength(1),
      );
      payload = [hubRow(ts: '2026-12-07 16:40:01', heart: 90)];
      await live.refresh();
      expect(live.current('302-1', 0)!.heartMedian, 75);
      expect(
        historyQueries.where((q) => q['step'] == '1' && q['label'] == '302-1'),
        hasLength(1),
      );
      // After a full gap, seed the empty buffer once again.
      history = [];
      payload = [hubRow(ts: '2026-12-07 17:40:02', heart: 90)];
      await live.refresh();
      expect(live.current('302-1', 0)!.heartMedian, isNull);
      await live.refresh();
      expect(
        historyQueries.where((q) => q['step'] == '1' && q['label'] == '302-1'),
        hasLength(2),
      );
    });

    test('an unreachable hub clears values and reports an error', () async {
      final live = LiveVitalService('http://127.0.0.1:${server.port}');
      await live.refresh();
      expect(live.current('302-1', 0), isNotNull);
      await server.close(force: true);
      await live.refresh();
      expect(live.current('302-1', 0), isNull);
      expect(live.error, contains('허브'));
      live.close();
    });

    test('a 부재 bed stays 부재 for 10 s of 판정중, then shows 측정 대기', () async {
      final live = LiveVitalService('http://127.0.0.1:${server.port}');
      addTearDown(live.close);
      Map<String, dynamic> at(String s, String presence) => hubRow(
        ts: '2026-12-07 16:40:$s',
        presence: presence,
        heart: null,
        breath: null,
      );
      Future<double?> fallAt(String s, String presence) async {
        payload = [at(s, presence)];
        await live.refresh();
        return live.current('302-1', 0)?.fall;
      }

      expect(await fallAt('00', '공실'), LiveFall.absent);
      // A stray echo: 판정중 for a few seconds, then empty again.
      expect(await fallAt('01', '판정중'), LiveFall.absent);
      expect(await fallAt('07', '판정중'), LiveFall.absent);
      expect(await fallAt('08', '공실'), LiveFall.absent);
      // Held rows are not written into the minute history.
      expect(
        live.rowsOf('302-1').where((r) => r.recordedAt?.second == 7),
        isEmpty,
      );
      // 판정중 that lasts 10 s turns into 측정 대기 (no row).
      expect(await fallAt('10', '판정중'), LiveFall.absent);
      expect(await fallAt('19', '판정중'), LiveFall.absent);
      expect(await fallAt('20', '판정중'), isNull);
      expect(await fallAt('25', '판정중'), isNull);
      // A person entering is confirmed as 재실 within the hold.
      expect(await fallAt('30', '공실'), LiveFall.absent);
      expect(await fallAt('31', '판정중'), LiveFall.absent);
      expect(await fallAt('34', '재실'), LiveFall.normal);
      // 판정중 after 재실 (not after 부재) is shown as 측정 대기 right away.
      expect(await fallAt('35', '판정중'), isNull);
      // An offline module is never held.
      expect(await fallAt('40', '공실'), LiveFall.absent);
      payload = [hubRow(online: false)];
      await live.refresh();
      expect(live.current('302-1', 0), isNull);
      expect(await fallAt('42', '판정중'), isNull);
    });
  });

  group('settings', () {
    test('hub address is stored and older files still load', () {
      final settings = MonitorSettings(hubUrl: 'http://127.0.0.1:8770');
      final restored = MonitorSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
      );
      expect(restored.hubUrl, 'http://127.0.0.1:8770');
      final legacy = MonitorSettings().toJson()..remove('hub');
      expect(MonitorSettings.fromJson(legacy).hubUrl, isNull);
      expect(
        () => MonitorSettings(hubUrl: 'ftp://x/y'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
