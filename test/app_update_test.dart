import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/services/app_update.dart';
import 'package:rhc_monitor/services/hub_client.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('rhc_update_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  const release = DashboardRelease(
    version: 'e6da388',
    sha256: 'ab',
    size: 3,
    signature: 'c2ln',
  );

  test('offers only a different build to an installed dashboard', () {
    final updater = AppUpdater(installDir: dir.path);
    expect(updater.localVersion, isNull);
    expect(updater.offers(release), isFalse); // development run: no version.txt

    File('${dir.path}\\version.txt').writeAsStringSync('921c69f\r\n');
    File('${dir.path}\\rhc_monitor_v2.exe').writeAsStringSync('MZ');
    expect(updater.localVersion, '921c69f');
    expect(updater.offers(release), isTrue);
    expect(updater.offers(null), isFalse);
    expect(
      updater.offers(
        const DashboardRelease(version: 'e6da388', sha256: 'ab', size: 3),
      ),
      isFalse, // unsigned: never offered
    );
    expect(
      updater.offers(
        const DashboardRelease(version: '921c69f', sha256: 'ab', size: 3),
      ),
      isFalse,
    );
  });

  test('reads the hub release and downloads it, checking the size', () async {
    final zip = utf8.encode('zip');
    var body = <String, Object>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/api/dashboard') {
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body));
      } else if (request.uri.path == '/api/dashboard/file') {
        request.response.add(zip);
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
    final hub = HubClient('http://127.0.0.1:${server.port}');
    try {
      expect(await hub.dashboardRelease(), isNull); // nothing uploaded yet

      body = {
        'version': 'e6da388',
        'sha256': 'ab',
        'size': 3,
        'uploaded': '2026-12-09 18:00:00',
        'note': '',
        'signature': 'c2ln',
      };
      final got = (await hub.dashboardRelease())!;
      expect(
        (got.version, got.size, got.uploaded, got.note, got.signature),
        ('e6da388', 3, '2026-12-09 18:00:00', null, 'c2ln'),
      );

      final target = File('${dir.path}\\sub\\dashboard.zip');
      final seen = <int>[];
      await hub.downloadDashboard(got, target, progress: seen.add);
      expect(target.readAsBytesSync(), zip);
      expect(seen.last, 3);

      const wrong = DashboardRelease(version: 'x', sha256: 'ab', size: 9);
      await expectLater(
        hub.downloadDashboard(wrong, target),
        throwsA(isA<StateError>()),
      );
      expect(target.existsSync(), isFalse);
    } finally {
      hub.close();
      await server.close(force: true);
    }
  });
}
