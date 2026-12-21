import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/services/hub_client.dart';

void main() {
  test('engine calls use the existing hub JSON action protocol', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HubClient('http://127.0.0.1:${server.port}');
    addTearDown(() async {
      client.close();
      await server.close(force: true);
    });
    final requests = <(String, String, String?, String?, String)>[];
    var status = 200;
    var auto = false;
    server.listen((request) async {
      final text = await request
          .cast<List<int>>()
          .transform(utf8.decoder)
          .join();
      final body = text.isEmpty ? null : jsonDecode(text);
      final action = request.uri.pathSegments.last;
      requests.add((
        request.method,
        request.uri.path,
        request.headers.value('X-MedicalRadar-Action'),
        request.headers.contentType?.mimeType,
        text,
      ));
      request.response.statusCode = status;
      if (status != 200) {
        request.response.write(jsonEncode({'error': '엔진을 사용할 수 없습니다.'}));
      } else if (action == 'engine' || action == 'settings') {
        if (action == 'settings') auto = (body as Map)['auto'] as bool;
        request.response.write(
          jsonEncode({
            'active': null,
            'auto': auto,
            'failed': ['abcd123'],
            'status': {'state': 'idle', 'detail': '', 'at': null},
            'packages': [
              {'version': 'abcd123', 'note': '시험 버전', 'published': null},
            ],
            'history': [
              {
                'at': '2026-12-21 09:30:00',
                'from': null,
                'to': 'abcd123',
                'result': 'self-test failed',
              },
            ],
          }),
        );
      } else {
        request.response.write(jsonEncode({'ok': true, 'state': 'testing'}));
      }
      await request.response.close();
    });

    final initial = (await client.engineStatus())!;
    expect(initial.active, isNull);
    expect(initial.auto, isFalse);
    expect(initial.failed, ['abcd123']);
    expect(initial.packages.single.version, 'abcd123');
    expect(initial.history.single.result, 'self-test failed');
    expect((await client.setEngineAuto(true)).auto, isTrue);
    await client.checkEngine();
    await client.applyEngine('abcd123');
    await client.rollbackEngine();
    expect(requests, [
      ('GET', '/api/engine', null, null, ''),
      (
        'POST',
        '/api/engine/settings',
        'settings',
        'application/json',
        '{"auto":true}',
      ),
      ('POST', '/api/engine/check', 'check', 'application/json', '{}'),
      (
        'POST',
        '/api/engine/apply',
        'apply',
        'application/json',
        '{"version":"abcd123"}',
      ),
      ('POST', '/api/engine/rollback', 'rollback', 'application/json', '{}'),
    ]);

    status = 404;
    expect(await client.engineStatus(), isNull);
    await expectLater(
      client.applyEngine('missing'),
      throwsA(isA<StateError>()),
    );
    status = 400;
    await expectLater(
      client.applyEngine('abcd123'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('엔진을 사용할 수 없습니다.'),
        ),
      ),
    );
    status = 401;
    await expectLater(client.engineStatus(), throwsA(isA<StateError>()));
  });
}
