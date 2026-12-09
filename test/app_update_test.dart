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

  test(
    'the installer really starts from this program and checks the signature',
    () async {
      // The way the dashboard launches it (cmd start, detached), against a
      // throwaway install folder and a fixture build signed by a test key.
      Future<String> install(String signature) async {
        final app = Directory('${dir.path}\\app')..createSync();
        File('${app.path}\\version.txt').writeAsStringSync('old1');
        File('${app.path}\\rhc_monitor_v2.exe').writeAsStringSync('old');
        Directory('${app.path}\\records').createSync();
        File('${app.path}\\records\\p.txt').writeAsStringSync('patient');
        final dl = Directory('${dir.path}\\dl')..createSync();
        final zip = File(
          'test/fixtures/test-update.zip',
        ).copySync('${dl.path}\\dashboard-new2.zip');
        final log = File('${dl.path}\\install-update.log');
        if (log.existsSync()) log.deleteSync();
        await AppUpdater(installDir: app.path).launchInstaller(
          zip,
          DashboardRelease(
            version: 'new2',
            sha256:
                '1125b4987e9c0f41fd2b2410c9a02e906abf057d5c30da174dd3a920da18c6f0',
            size: 271,
            signature: signature,
          ),
          keyXml: File('test/fixtures/test-update-key.xml').readAsStringSync(),
          waitPid: 999999, // the test keeps running: wait for no process
        );
        for (var i = 0; i < 150; i++) {
          if (log.existsSync() &&
              RegExp(r'installed|failed').hasMatch(log.readAsStringSync())) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        expect(
          File('${app.path}\\records\\p.txt').readAsStringSync(),
          'patient',
        );
        return File('${app.path}\\version.txt').readAsStringSync().trim();
      }

      final good = File(
        'test/fixtures/test-update.zip.sig',
      ).readAsStringSync().trim();
      final forged = '${good.substring(0, 10)}A${good.substring(11)}';
      expect(await install(forged), 'old1');
      expect(await install(good), 'new2');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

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
