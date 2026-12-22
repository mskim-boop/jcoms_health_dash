import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/services/hub_client.dart';

void main() {
  test('hub GET, POST use the fall-level JSON action protocol', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final hub = HubClient('http://127.0.0.1:${server.port}');
    addTearDown(() async {
      hub.close();
      await server.close(force: true);
    });
    final requests = <(String, String, String?, String?, String)>[];
    var status = 200;
    var level = 1;
    server.listen((request) async {
      final text = await utf8.decoder.bind(request).join();
      requests.add((
        request.method,
        request.uri.path,
        request.headers.value('X-MedicalRadar-Action'),
        request.headers.contentType?.mimeType,
        text,
      ));
      request.response.statusCode = status;
      if (status == 200) {
        if (request.method == 'POST') level = jsonDecode(text)['level'] as int;
        request.response.write(jsonEncode({'level': level}));
      } else if (status == 404) {
        request.response.write('Not found');
      } else {
        request.response.write(jsonEncode({'error': 'bad level'}));
      }
      await request.response.close();
    });
    expect(await hub.fallLevel(), 1);
    expect(await hub.setFallLevel(4), 4);
    expect(requests, [
      ('GET', '/api/fall-level', null, null, ''),
      (
        'POST',
        '/api/fall-level',
        'fall-level',
        'application/json',
        '{"level":4}',
      ),
    ]);
    status = 404;
    expect(await hub.fallLevel(), isNull);
    await expectLater(hub.setFallLevel(1), throwsA(isA<StateError>()));
    status = 400;
    await expectLater(hub.fallLevel(), throwsA(isA<StateError>()));
    await expectLater(hub.setFallLevel(2), throwsA(isA<StateError>()));
    status = 200;
    level = 5;
    await expectLater(hub.fallLevel(), throwsFormatException);
    await expectLater(hub.setFallLevel(0), throwsArgumentError);
  });
}
