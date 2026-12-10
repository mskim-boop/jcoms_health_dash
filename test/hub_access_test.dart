import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/services/hub_access.dart';
import 'package:rhc_monitor/services/hub_client.dart';

/// A throwaway certificate made like the hub's own (MedicalRadar
/// server/hub_crypto.py); it protects nothing.
const _cert = 'test/fixtures/test-hub-cert.pem';
const _key = 'test/fixtures/test-hub-key.pem';
const _token = 'test-token-0123456789abcdefghij';

void main() {
  late HttpServer server;
  late String fingerprint;
  final seen = <String?>[];

  setUpAll(() async {
    final context = SecurityContext()
      ..useCertificateChain(_cert)
      ..usePrivateKey(_key);
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    server.listen((request) async {
      final auth = request.headers.value(HttpHeaders.authorizationHeader);
      seen.add(auth);
      if (auth != 'Bearer $_token') {
        request.response.statusCode = 401;
        request.response.write(
          jsonEncode({'error': 'wrong or missing hub access code'}),
        );
      } else {
        request.response.write(jsonEncode({'version': 'e6da388'}));
      }
      await request.response.close();
    });
    final pem = File(
      _cert,
    ).readAsLinesSync().where((l) => !l.startsWith('-----')).join();
    fingerprint = sha256.convert(base64.decode(pem)).toString();
  });

  tearDownAll(() => server.close(force: true));

  String url() => 'https://127.0.0.1:${server.port}';

  test('reads the access code line', () {
    expect(HubAccess.parse(null), isNull);
    expect(HubAccess.parse('$_token.abc'), isNull);
    final access = HubAccess.parse(' $_token.${'AB' * 32}\r\n')!;
    expect((access.token, access.fingerprint), (_token, 'ab' * 32));
  });

  test('talks HTTPS to the pinned hub certificate with the token', () async {
    seen.clear();
    final hub = HubClient(url(), accessCode: '$_token.$fingerprint');
    try {
      final release = await hub.dashboardRelease();
      expect(release, isNull); // the fake answers without size/sha
      expect(seen, ['Bearer $_token']);
    } finally {
      hub.close();
    }
  });

  test('refuses a hub whose certificate is not the pinned one', () async {
    seen.clear();
    final hub = HubClient(url(), accessCode: '$_token.${'0' * 64}');
    try {
      await expectLater(hub.dashboardRelease(), throwsA(isA<Exception>()));
      expect(seen, isEmpty); // nothing reached it: no token was sent
    } finally {
      hub.close();
    }
  });

  test('a wrong token is answered with the hub refusal', () async {
    final hub = HubClient(
      url(),
      accessCode: 'wrong-token-0123456789abcd.$fingerprint',
    );
    try {
      await expectLater(
        hub.dashboardRelease(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('허브 접속 코드가 맞지 않습니다'),
          ),
        ),
      );
    } finally {
      hub.close();
    }
  });

  test('https settings need the access code', () {
    expect(
      () => MonitorSettings(hubUrl: 'https://192.168.0.10:8770'),
      throwsFormatException,
    );
    final settings = MonitorSettings(
      hubUrl: 'https://192.168.0.10:8770',
      hubAccessCode: '$_token.$fingerprint',
    );
    final again = MonitorSettings.fromJson(
      jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
    );
    expect(again.hubAccessCode, '$_token.$fingerprint');
    expect(
      MonitorSettings(hubUrl: 'http://127.0.0.1:8770').hubAccessCode,
      isNull,
    );
  });
}
