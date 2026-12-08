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
  Map<String, dynamic>? learnJob;
  var learnPolls = 0;
  Map<String, dynamic>? rollout;
  final uploads = <List<int>>[];
  final wifi = <String, Map<String, dynamic>>{};
  final hubAddresses = <String, Map<String, dynamic>>{};

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    Object? body;
    var status = 200;
    if (request.method == 'POST' && path == '/api/firmware') {
      // Raw image upload: kept "on the hub PC" under a hub path.
      final bytes = await request.fold<List<int>>([], (a, b) => a..addAll(b));
      final name = Uri.decodeComponent(
        request.headers.value('X-File-Name') ?? 'firmware.bin',
      );
      if (request.headers.value('X-MedicalRadar-Action') != 'firmware' ||
          request.headers.contentType?.mimeType != 'application/octet-stream' ||
          request.contentLength != bytes.length) {
        status = 403;
        body = {'error': 'missing header'};
      } else if (bytes.isEmpty || bytes.first != 0xE9) {
        status = 400;
        body = {'error': 'not an ESP32 application image (.bin)'};
      } else {
        uploads.add(bytes);
        body = {
          'path': 'C:/hub/firmware/$name',
          'size': bytes.length,
          'sha256': '00',
        };
      }
    } else if (request.method == 'POST') {
      // Like the real hub (hub_api.py), read only Content-Length bytes: a
      // chunked body arrives there as an empty one.
      final text = await utf8.decoder.bind(request).join();
      final json =
          (request.contentLength < 0 ? <String, dynamic>{} : jsonDecode(text))
              as Map<String, dynamic>;
      final action = path.split('/').last;
      if (request.headers.value('X-MedicalRadar-Action') != action ||
          !(action == 'install' ||
              action == 'uninstall' ||
              action == 'learn' ||
              action == 'all' ||
              action == 'wifi' ||
              action == 'scan' ||
              action == 'hub-address')) {
        status = 403;
        body = {'error': 'missing header'};
      } else if (action == 'hub-address') {
        posts.add({'route': path, ...json});
        final address = json['address'] as String?;
        if (address == '10.9.9.9' && json['force'] != true) {
          status = 400;
          body = {
            'error':
                'nothing answers at 10.9.9.9:55011: start the hub there first',
          };
        } else {
          body = [
            for (final serial in json['serials'] as List<dynamic>)
              hubAddresses[serial as String] = {
                'serial': serial,
                'wanted': address == null
                    ? null
                    : {
                        'address': '$address:${json['port']}',
                        'state': 'pending',
                        'detail': null,
                      },
                'module': {
                  'online': true,
                  'hub': '192.168.0.10:55011',
                  'hubState': 'confirmed',
                  'hubFailed': null,
                  'at': '2026-12-08 17:00:00',
                },
              },
          ];
        }
      } else if (action == 'scan') {
        posts.add({'route': path, ...json});
        body = json['serial'] == 'HRS-2026-0001'
            ? {
                'serial': json['serial'],
                'networks': [
                  {
                    'ssid': 'office',
                    'rssi': -45,
                    'channel': 8,
                    'secured': true,
                  },
                  {
                    'ssid': 'guest',
                    'rssi': -80,
                    'channel': 1,
                    'secured': false,
                  },
                ],
              }
            : null;
        if (body == null) {
          status = 400;
          body = {'error': 'module is not connected'};
        }
      } else if (action == 'wifi') {
        posts.add({'route': path, ...json});
        final networks = json['networks'] as List<dynamic>;
        if (networks.isEmpty || networks.length > 3) {
          status = 400;
          body = {'error': 'networks: 1 to 3 Wi-Fi networks'};
        } else {
          body = [
            for (final serial in json['serials'] as List<dynamic>)
              wifi[serial as String] = {
                'serial': serial,
                'wanted': {
                  'id': 'a1b2c3d4',
                  'state': 'pending',
                  'detail': null,
                  'networks': [
                    for (final n in networks.cast<Map<String, dynamic>>())
                      {
                        'ssid': n['ssid'],
                        'password': !n.containsKey('password')
                            ? 'keep'
                            : n['password'] == ''
                            ? 'open'
                            : 'set',
                      },
                  ],
                },
                'module': {
                  'online': true,
                  'ssid': 'office',
                  'network': 1,
                  'count': 1,
                  'rssi': -51,
                  'at': '2026-12-08 15:00:00',
                },
              },
          ];
        }
      } else if (action == 'all') {
        posts.add({'route': path, ...json});
        if (json['path'] != 'C:/hub/firmware/hrs_com3_wifi.bin') {
          status = 400;
          body = {'error': 'not an ESP32 application image (.bin)'};
        } else {
          rollout = {
            'state': 'running',
            'file': 'hrs_com3_wifi.bin',
            'current': 'HRS-2026-0001',
            'modules': [
              for (final e in assigned.entries)
                {
                  'serial': e.key,
                  'label': e.value,
                  'state': e.key.endsWith('1') ? 'updating' : 'pending',
                  'sent': e.key.endsWith('1') ? 500 : 0,
                  'total': 1000,
                },
            ],
            'started': '2026-12-08 14:00:00',
          };
          body = rollout;
        }
      } else if (action == 'learn') {
        posts.add({...json, 'path': path});
        if (assigned[json['serial']] == null) {
          status = 400;
          body = {'error': 'install the module on a bed first'};
        } else {
          learnJob = {
            'serial': json['serial'],
            'state': 'preparing',
            'message': '감지 구역에서 나가세요 · 8초',
            'progress': 0.0,
            'running': true,
            'geometry': json['geometry'],
            'result': null,
            'started': '2026-12-08 11:30:00',
          };
          body = learnJob;
        }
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
    } else if (path == '/api/hub-address') {
      final serial = request.uri.queryParameters['serial'];
      body = serial == null
          ? hubAddresses.values.toList()
          : hubAddresses[serial] ??
                {'serial': serial, 'wanted': null, 'module': null};
    } else if (path == '/api/wifi') {
      final serial = request.uri.queryParameters['serial'];
      body = serial == null
          ? wifi.values.toList()
          : wifi[serial] ?? {'serial': serial, 'wanted': null, 'module': null};
    } else if (path == '/api/ota/all') {
      if (rollout == null) {
        status = 404;
        body = {'error': 'no hospital-wide update since the hub started'};
      } else {
        body = rollout;
      }
    } else if (path == '/api/learn') {
      if (learnJob != null && ++learnPolls >= 2) {
        learnJob = {
          ...learnJob!,
          'state': 'done',
          'message': '학습 완료 · 새 프로필로 계산합니다',
          'progress': 1.0,
          'running': false,
          'result': {'floorBaselineDb': 41.25, 'previousFloorBaselineDb': 42.5},
        };
      }
      body = {
        'job': learnJob,
        'geometry': {
          'height': 2.9,
          'left': -0.4,
          'right': 0.4,
          'front': -1,
          'back': 1,
          'margin': 0.8,
          'bed_height': 0.3,
        },
      };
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

  test(
    'empty-room learning: start, follow progress, read the result',
    () async {
      final controller = DashboardController(
        patientRepository: _Patients(),
        assignmentStore: AssignmentStore(directory: dir),
      );
      await controller.init();
      await expectLater(
        controller.startLearn('HRS-2026-0002', {'height': 2.9}),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            '먼저 모듈을 이 침대에 설치하고 저장해 주세요.',
          ),
        ), // not installed: the hub's English refusal, shown in Korean
      );
      final bed1 = controller.allBeds.firstWhere((b) => b.label == '302-1');
      await controller.assignModule(bed1, 'HRS-2026-0001');
      final before = await controller.learnStatus('HRS-2026-0001');
      expect(before.job, isNull);
      expect(before.geometry!['height'], 2.9);
      expect(before.geometry!['front'], -1.0);
      final started = await controller.startLearn('HRS-2026-0001', {
        'height': 2.8,
        'margin': 0.8,
      });
      expect((started.state, started.running), ('preparing', true));
      expect(hub.posts.last['geometry'], {'height': 2.8, 'margin': 0.8});
      expect(
        (await controller.learnStatus('HRS-2026-0001')).job!.running,
        isTrue,
      );
      final done = (await controller.learnStatus('HRS-2026-0001')).job!;
      expect((done.done, done.running, done.progress), (true, false, 1.0));
      expect(
        (done.previousFloorBaselineDb, done.floorBaselineDb),
        (42.5, 41.25),
      );
      controller.dispose();
    },
  );

  test('hospital-wide firmware update: start and follow it', () async {
    final controller = DashboardController(
      patientRepository: _Patients(),
      assignmentStore: AssignmentStore(directory: dir),
    );
    await controller.init();
    expect(await controller.firmwareRolloutStatus(), isNull);
    // A file of this PC: the dashboard sends it to the hub (which may run on
    // another PC) and starts the update with the hub's own path.
    final readme = File('${dir.path}/readme.txt')..writeAsStringSync('hello');
    final image = File('${dir.path}/hrs_com3_wifi.bin')
      ..writeAsBytesSync([0xE9, ...List.filled(5000, 7)]);
    await expectLater(
      controller.startFirmwareRollout(readme.path),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          '펌웨어 파일이 아닙니다. hrs_com3_wifi 빌드의 .bin 파일을 선택해 주세요.',
        ),
      ),
    );
    await expectLater(
      controller.startFirmwareRollout('${dir.path}/missing.bin'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          '펌웨어 파일을 읽을 수 없습니다. 파일 경로를 확인해 주세요.',
        ),
      ),
    );
    expect(hub.rollout, isNull); // nothing started by the refused files
    final started = await controller.startFirmwareRollout(image.path);
    expect((started.running, started.file), (true, 'hrs_com3_wifi.bin'));
    expect(hub.uploads.single, image.readAsBytesSync());
    expect(hub.posts.last, {
      'route': '/api/ota/all',
      'path': 'C:/hub/firmware/hrs_com3_wifi.bin',
    }); // the body arrived (sized, not chunked)
    final status = (await controller.firmwareRolloutStatus())!;
    expect(status.current, 'HRS-2026-0001');
    expect(status.modules.map((m) => (m.serial, m.state)), [
      ('HRS-2026-0001', 'updating'),
      ('HRS-2026-0002', 'pending'),
    ]);
    expect(status.modules.first.progress, 0.5);
    expect(status.count('pending'), 1);
    controller.dispose();
  });

  test('hub address: move modules, refusal, forget', () async {
    final controller = DashboardController(
      patientRepository: _Patients(),
      assignmentStore: AssignmentStore(directory: dir),
    );
    await controller.init();
    final none = await controller.moduleHubAddress('HRS-2026-0001');
    expect((none.wantedAddress, none.hasReport), (null, false));
    await expectLater(
      controller.setModuleHubAddress(['HRS-2026-0001'], '10.9.9.9'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          startsWith('그 주소에서 허브가 응답하지 않습니다.'),
        ),
      ),
    );
    final moved = await controller.setModuleHubAddress(
      ['HRS-2026-0001', 'HRS-2026-0002'],
      '192.168.0.20',
      port: 55011,
    );
    expect(hub.posts.last, {
      'route': '/api/hub-address',
      'serials': ['HRS-2026-0001', 'HRS-2026-0002'],
      'address': '192.168.0.20',
      'port': 55011,
    });
    expect(moved.map((m) => (m.serial, m.wantedAddress, m.wantedState)), [
      ('HRS-2026-0001', '192.168.0.20:55011', 'pending'),
      ('HRS-2026-0002', '192.168.0.20:55011', 'pending'),
    ]);
    final one = await controller.moduleHubAddress('HRS-2026-0001');
    expect(
      (one.hub, one.hubState, one.online),
      ('192.168.0.10:55011', 'confirmed', true),
    );
    await controller.setModuleHubAddress(
      ['HRS-2026-0001'],
      '10.9.9.9',
      force: true,
    );
    expect(hub.posts.last['force'], true);
    final forgot = await controller.setModuleHubAddress([
      'HRS-2026-0002',
    ], null);
    expect(forgot.single.wantedAddress, isNull);
    expect(hub.posts.last.containsKey('port'), false);
    expect((await controller.allModuleHubAddresses()).length, 2);
    controller.dispose();
  });

  test('module answers are explained in Korean', () {
    expect(
      HubClient.explainHubError('module: WIFI_SCAN_FAILED'),
      '모듈이 Wi‑Fi 검색에 실패했습니다. 다시 시도해 주세요.',
    );
  });

  test('module Wi-Fi: store a list, read it back without passwords', () async {
    final controller = DashboardController(
      patientRepository: _Patients(),
      assignmentStore: AssignmentStore(directory: dir),
    );
    await controller.init();
    final none = await controller.moduleWifi('HRS-2026-0001');
    expect((none.wantedState, none.hasReport), (null, false));
    await expectLater(
      controller.setModuleWifi(['HRS-2026-0001'], []),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Wi‑Fi는 1~3개까지 입력할 수 있습니다.',
        ),
      ),
    );
    final saved = await controller.setModuleWifi(
      ['HRS-2026-0001', 'HRS-2026-0002'],
      const [
        WifiNetworkInput('ward-3f', 'secret123'),
        WifiNetworkInput('office'),
        WifiNetworkInput('guest', ''),
      ],
    );
    expect(saved.map((w) => w.serial), ['HRS-2026-0001', 'HRS-2026-0002']);
    expect(hub.posts.last['networks'], [
      {'ssid': 'ward-3f', 'password': 'secret123'},
      {'ssid': 'office'}, // left out: the hub or the module keeps it
      {'ssid': 'guest', 'password': ''},
    ]);
    final one = await controller.moduleWifi('HRS-2026-0001');
    expect(one.wantedState, 'pending');
    expect(one.wantedNetworks.map((n) => (n.ssid, n.password)), [
      ('ward-3f', 'set'),
      ('office', 'keep'),
      ('guest', 'open'),
    ]);
    expect(
      (one.ssid, one.rssi, one.network, one.hasReport),
      ('office', -51, 1, true),
    );
    expect((await controller.allModuleWifi()).length, 2);
    final seen = await controller.scanModuleWifi('HRS-2026-0001');
    expect(seen.map((n) => (n.ssid, n.rssi, n.secured)), [
      ('office', -45, true),
      ('guest', -80, false),
    ]);
    await expectLater(
      controller.scanModuleWifi('HRS-2026-0002'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          startsWith('모듈이 허브에 연결되어 있지 않습니다.'),
        ),
      ),
    );
    controller.dispose();
  });

  test('layout presets: save, replace, delete, persist, validate', () async {
    final store = AssignmentStore(directory: dir);
    final controller = DashboardController(
      patientRepository: _Patients(),
      assignmentStore: store,
    );
    await controller.init();
    LayoutPreset preset(String name, double height, [double left = -0.4]) =>
        LayoutPreset(
          name: name,
          heightCm: height,
          zone: {
            'left': left,
            'right': 0.4,
            'front': -1,
            'back': 1,
            'margin': 0.8,
            'bed_height': 0.3,
          },
        );
    await controller.saveLayoutPreset(preset(' 2인실 창가 ', 290));
    await controller.saveLayoutPreset(preset('1인실', 270, -0.5));
    await controller.saveLayoutPreset(preset('2인실 창가', 280)); // replaces
    expect(controller.layoutPresets.map((p) => p.name), ['1인실', '2인실 창가']);
    expect(controller.layoutPresets.last.heightCm, 280);
    expect(controller.layoutPresets.first.geometry, {
      'left': -0.5,
      'right': 0.4,
      'front': -1.0,
      'back': 1.0,
      'margin': 0.8,
      'bed_height': 0.3,
      'height': 2.7,
    });
    final reloaded = (await store.loadSettings())!;
    expect(reloaded.layoutPresets.map((p) => p.name), ['1인실', '2인실 창가']);
    expect(reloaded.hubUrl, hub.url); // other settings untouched
    await controller.deleteLayoutPreset('1인실');
    expect(controller.layoutPresets.map((p) => p.name), ['2인실 창가']);
    expect(() => preset('', 290), throwsFormatException);
    expect(
      () => preset('bad', 290, 0.5),
      throwsFormatException,
    ); // left >= right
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
