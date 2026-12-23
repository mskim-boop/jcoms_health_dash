import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/logic/record_range.dart';
import 'package:rhc_monitor/models/heart_correction.dart';
import 'package:rhc_monitor/services/hub_client.dart';

DateTime _at(int hour, [int minute = 0, int second = 0]) =>
    DateTime(2024, 2, 29, hour, minute, second);

RecordRange _range(DateTime start, DateTime end) =>
    RecordRange.custom(start, end, now: DateTime(2027));

void main() {
  group('hub history', () {
    late HubClient client;
    late List<Map<String, String>> queries;
    late List<List<String>> pages;

    setUp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      client = HubClient('http://127.0.0.1:${server.port}');
      addTearDown(client.close);
      queries = [];
      pages = [];
      server.listen((request) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api/history');
        queries.add(request.uri.queryParameters);
        final stamps = pages.isEmpty ? <String>[] : pages.removeAt(0);
        request.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'rows': [
                for (final ts in stamps)
                  {
                    'ts': '2024-02-29 $ts',
                    'presence': ts == '09:00:01' ? '판정중' : '재실',
                    'heart': ts == '09:00:00' ? 90 : 70,
                    'breath': 18,
                  },
              ],
            }),
          )
          ..close();
      });
    });

    test(
      'sends local from/to, clamps row count and changes step after four hours',
      () async {
        await client.history('201-1', _range(_at(9), _at(13)), limit: 999999);
        expect(queries.single, {
          'label': '201-1',
          'from': '2024-02-29 09:00:00',
          'to': '2024-02-29 13:00:59',
          'step': '1',
          'limit': '604800',
        });
        await client.history(
          '201-1',
          RecordRange.custom(_at(9), _at(13, 1), now: _at(13, 1, 30)),
        );
        expect(queries.last['step'], '60');
        expect(queries.last['to'], '2024-02-29 13:01:30');
      },
    );

    test(
      'heart correction queries the prior ten minutes at the selected step',
      () async {
        pages = [
          ['08:50:00', '08:59:00', '09:00:00'],
        ];
        final result = await client.history(
          '201-1',
          _range(_at(9), _at(15)),
          includeHeartMedian: true,
        );
        expect(queries.single['from'], '2024-02-29 08:50:00');
        expect(queries.single['step'], '60');
        expect(result.rows.single.recordedAt, _at(9));
        expect(result.rows.single.heartMedian, 70);
        expect(
          heartRateForDisplay(
            result.rows.single.heart,
            HeartCorrection.quarterSwing,
            median: result.rows.single.heartMedian,
          ),
          75,
        );
      },
    );

    test('pages from last raw timestamp even when filtered out', () async {
      pages = [
        ['09:00:00', '09:00:01'],
        ['09:00:02'],
      ];
      final result = await client.history(
        '201-1',
        _range(_at(9), _at(10)),
        limit: 2,
      );
      expect(queries.last['from'], '2024-02-29 09:00:02');
      expect(result.rows.map((row) => row.recordedAt), [_at(9), _at(9, 0, 2)]);
      expect(result.paged, isTrue);
    });

    test(
      'minute pages respect the current assignment and resume on a full minute',
      () async {
        pages = [
          ['09:01:00', '09:02:00'],
          ['09:03:00'],
        ];
        final result = await client.history(
          '201-1',
          _range(_at(9), _at(15)),
          limit: 2,
          measurementsSince: _at(9, 0, 25).toUtc(),
        );
        expect(queries.first['from'], '2024-02-29 09:01:00');
        expect(queries.last['from'], '2024-02-29 09:03:00');
        expect(result.rows.length, 3);
        expect(result.step, 60);
      },
    );

    test('stale requests stop before fetching further pages', () async {
      await expectLater(
        client.history(
          '201-1',
          _range(DateTime(2024, 1, 1), _at(9)),
          isCurrent: () => false,
        ),
        throwsStateError,
      );
      expect(queries, hasLength(1));
    });

    test(
      'empty archived windows still advance through the selected end',
      () async {
        final result = await client.history(
          '201-1',
          _range(DateTime(2024, 1, 1), _at(9)),
        );
        expect(queries.first['to'], '2024-01-30 23:59:59');
        expect(queries.last['from'], '2024-01-31 00:00:00');
        expect(queries.last['to'], '2024-02-29 09:00:59');
        expect(result.paged, isTrue);
      },
    );
  });
}
