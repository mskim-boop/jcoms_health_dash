import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/services/assignment_store.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/services/patient_repository.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';

/// Minimal hub: modules, installation rules of hub_store.install, live rows.
class FakeHub {
  late HttpServer server;
  final assigned = <String, String?>{
    'HRS-2026-0001': null,
    'HRS-2026-0002': null,
  };
  final values = <String, Map<String, dynamic>>{};
  final posts = <Map<String, dynamic>>[];

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    Object? body;
    var status = 200;
    if (request.method == 'POST') {
      final json =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      final action = path.split('/').last;
      if (request.headers.value('X-MedicalRadar-Action') != action ||
          !(action == 'install' || action == 'uninstall')) {
        status = 403;
        body = {'error': 'missing header'};
      } else {
        posts.add({...json, 'path': path});
        final serial = json['serial'] as String;
        final label = action == 'uninstall'
            ? null
            : '${json['room']}-${json['bedNo']}';
        if (label != null) {
          assigned.updateAll((serial, l) => l == label ? null : l);
        }
        assigned[serial] = label;
        values[serial] = {
          for (final e in json.entries)
            if (!const {'serial', 'room', 'bedNo'}.contains(e.key))
              e.key: e.value,
          'installedAt': '2026-12-08 11:00:00',
        };
        body = {'ok': true};
      }
    } else if (path == '/api/devices') {
      body = [
        for (final e in assigned.entries)
          {
            'serial': e.key,
            'online': true,
            'label': e.value,
            'installation': e.value == null ? null : values[e.key],
          },
      ];
    } else if (path == '/api/live') {
      body = [
        for (final e in assigned.entries)
          {
            'serial': e.key,
            'label': e.value,
            'online': true,
            'ts': '2026-12-07 17:00:00',
            'presence': '재실',
            'heart': e.key.endsWith('1') ? 70.0 : 80.0,
            'breath': 15.0,
            'fall': false,
          },
      ];
    } else {
      status = 404;
      body = {'error': 'not found'};
    }
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await request.response.close();
  }
}

class _Patients extends PatientRepository {
  @override
  Future<Map<String, List<Bed>>> loadRooms() async => {
    '302': [
      for (var i = 1; i <= 2; i++)
        Bed(
          room: '302',
          bedNo: i,
          name: '예시 환자 $i',
          patientId: 'P-$i',
          age: '80',
          gender: '여',
          bloodType: '-',
          disease: '-',
          notes: '-',
        ),
    ],
  };
}

void main() {
  late FakeHub hub;
  late Directory dir;

  setUp(() async {
    hub = FakeHub();
    await hub.start();
    dir = await Directory.systemTemp.createTemp('jcoms-test-');
    await AssignmentStore(
      directory: dir,
    ).saveSettings(MonitorSettings(hubUrl: hub.url));
  });

  tearDown(() async {
    await hub.server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('client lists modules and installs with the action header', () async {
    final client = HubClient(hub.url);
    await client.install(
      'HRS-2026-0001',
      '302',
      1,
      const ModuleInstallation(heightCm: 210, mount: 'wall', installer: '김'),
    );
    expect(hub.posts.last['path'], '/api/install');
    expect(hub.posts.last['heightCm'], 210);
    expect(
      hub.posts.last.containsKey('tiltDeg'),
      isFalse,
    ); // empty values are not sent
    final modules = await client.modules();
    expect(
      modules.firstWhere((m) => m.serial == 'HRS-2026-0001').label,
      '302-1',
    );
    await client.unassign('HRS-2026-0001');
    expect(hub.assigned['HRS-2026-0001'], isNull);
    expect(hub.posts.last['path'], '/api/uninstall');
    client.close();
  });

  test('installation values: kept, changed, and read back', () async {
    final controller = DashboardController(
      patientRepository: _Patients(),
      assignmentStore: AssignmentStore(directory: dir),
    );
    await controller.init();
    final bed1 = controller.allBeds.firstWhere((b) => b.label == '302-1');
    const values = ModuleInstallation(
      heightCm: 210,
      tiltDeg: -30,
      mount: 'ceiling',
      position: '침대 머리맡',
    );
    await controller.assignModule(bed1, 'HRS-2026-0001', values);
    final read = controller.moduleInstallation('302-1')!;
    expect(read.sameValues(values), isTrue);
    expect(read.installedAt, '2026-12-08 11:00:00');
    final sent = hub.posts.length;
    await controller.assignModule(bed1, 'HRS-2026-0001', values);
    await controller.assignModule(bed1, 'HRS-2026-0001'); // no values: keep
    expect(hub.posts.length, sent);
    await controller.assignModule(
      bed1,
      'HRS-2026-0001',
      const ModuleInstallation(heightCm: 220, mount: 'ceiling'),
    );
    expect(hub.posts.length, sent + 1); // changed values: new installation
    expect(controller.moduleInstallation('302-1')!.heightCm, 220);
    expect(controller.moduleInstallation('302-1')!.position, isNull);
    controller.dispose();
  });

  test('controller attaches, moves and detaches modules', () async {
    final controller = DashboardController(
      patientRepository: _Patients(),
      assignmentStore: AssignmentStore(directory: dir),
    );
    await controller.init();
    expect(controller.isLive, isTrue);
    final bed1 = controller.allBeds.firstWhere((b) => b.label == '302-1');
    final bed2 = controller.allBeds.firstWhere((b) => b.label == '302-2');
    expect(controller.vitalFor(bed1), isNull); // nothing assigned yet

    await controller.assignModule(bed1, 'HRS-2026-0001');
    expect(controller.moduleSerial('302-1'), 'HRS-2026-0001');
    expect(controller.vitalFor(bed1)!.heart, 70.0);

    // The second module takes bed 1; the first one is left unassigned.
    await controller.assignModule(bed1, 'HRS-2026-0002');
    expect(controller.moduleSerial('302-1'), 'HRS-2026-0002');
    expect(controller.vitalFor(bed1)!.heart, 80.0);
    await controller.assignModule(bed2, 'HRS-2026-0001');
    expect(controller.moduleSerial('302-2'), 'HRS-2026-0001');

    await controller.assignModule(bed2, '');
    expect(controller.moduleSerial('302-2'), isNull);
    expect(controller.vitalFor(bed2), isNull);
    // Unchanged serial sends nothing.
    final before = hub.posts.length;
    await controller.assignModule(bed1, 'HRS-2026-0002');
    expect(hub.posts.length, before);
    await expectLater(
      controller.assignModule(bed1, 'bad'),
      throwsA(isA<StateError>()),
    );
    controller.dispose();
  });
}
