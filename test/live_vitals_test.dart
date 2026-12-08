import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/models/bed.dart';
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
  'serial': 'HRS-2026-0001',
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
      expect(bed.reasons, contains('낙상 위험'));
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

    setUp(() async {
      payload = [hubRow()];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response
          ..statusCode = request.uri.path == '/api/live' ? 200 : 404
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(payload));
        request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test(
      'refresh keeps the current value and one history row per second',
      () async {
        final live = LiveVitalService('http://127.0.0.1:${server.port}');
        await live.refresh();
        await live.refresh(); // same timestamp: not duplicated
        payload = [hubRow(ts: '2026-12-07 16:40:01', heart: 73.0)];
        await live.refresh();
        expect(live.error, isNull);
        expect(live.current('302-1', 0)!.heart, 73.0);
        expect(live.rowsOf('302-1').map((r) => r.heart), [72.4, 73.0]);
        payload = [hubRow(online: false)];
        await live.refresh();
        expect(live.current('302-1', 0), isNull);
        live.close();
      },
    );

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
