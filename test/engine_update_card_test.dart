import 'dart:io';
import 'dart:ui' as ui;

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/main.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/models/vital_row.dart';
import 'package:rhc_monitor/services/app_update.dart';
import 'package:rhc_monitor/services/assignment_store.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/services/patient_repository.dart';
import 'package:rhc_monitor/services/vital_data_service.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';
import 'package:rhc_monitor/widgets/engine_update_card.dart';
import 'package:rhc_monitor/widgets/firmware_rollout_dialog.dart';

const _check = ValueKey('engine-check');
const _apply = ValueKey('engine-apply');
const _rollback = ValueKey('engine-rollback');
const _auto = ValueKey('engine-auto');
const _captureKey = ValueKey('capture');
const _dashboardTile = ValueKey('settings-update-overview-dashboard');
const _engineTile = ValueKey('settings-update-overview-engine');
const _firmwareTile = ValueKey('settings-update-overview-firmware');
const _newVersion = 'a1b2c3d';
const _oldVersion = '789abcd';
const _restartWarning =
    '모든 모듈의 레이더 엔진을 다시 시작합니다. '
    '낙상 상태는 유지되고, 심박·호흡은 약 20초 동안 비어 보일 수 있습니다.';

final _captureDir = Platform.environment['ENGINE_CARD_CAPTURE_DIR'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (_captureDir != null) {
    setUpAll(() async {
      final loader = FontLoader('NotoSansKR');
      for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
        loader.addFont(
          rootBundle.load('assets/fonts/NotoSansCJKkr-$weight.otf'),
        );
      }
      await loader.load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
  }

  testWidgets('a hub without engine updates explains the required hub update', (
    tester,
  ) async {
    final hub = _FakeHub()..snapshot = null;
    await _open(tester, hub);
    expect(find.text('이 허브는 엔진 업데이트를 지원하지 않습니다 (허브 업데이트 필요)'), findsOneWidget);
    expect(find.byKey(_check), findsNothing);
    expect(find.byKey(_apply), findsNothing);
    expect(find.byKey(_rollback), findsNothing);
    expect(find.byKey(_auto), findsNothing);
    await _close(tester);
  });

  testWidgets(
    'idle shows received package, recent history, setting, and check refreshes',
    (tester) async {
      final hub = _FakeHub();
      hub.snapshot!['history'] = [
        {
          'at': '2026-12-19 09:00:00',
          'from': null,
          'to': 'obsolete',
          'result': 'applied',
        },
        ...hub.snapshot!['history'] as List,
        for (var minute = 1; minute <= 3; minute++)
          {
            'at': '2026-12-21 09:0$minute:00',
            'to': 'bad$minute',
            'result': 'self-test failed',
          },
        {
          'at': '2026-12-21 09:05:00',
          'from': 'bad4',
          'to': _oldVersion,
          'result': 'rolled back',
        },
      ];
      await _open(tester, hub);
      expect(find.text(_oldVersion), findsOneWidget);
      expect(find.text(_newVersion), findsOneWidget);
      expect(find.text('기존 엔진'), findsOneWidget);
      expect(find.text('낙상 감지 안정성 개선'), findsOneWidget);
      expect(find.textContaining('게시일 2026.12.21'), findsOneWidget);
      expect(find.text('상태  대기'), findsOneWidget);
      expect(
        find.textContaining('마지막 확인  2026-12-21 09:30:00'),
        findsOneWidget,
      );
      expect(find.textContaining('기본 엔진 → $_oldVersion · 적용'), findsNothing);
      await _tap(tester, find.byKey(const ValueKey('engine-history')));
      expect(find.textContaining('기본 엔진 → $_oldVersion · 적용'), findsOneWidget);
      expect(find.textContaining('obsolete'), findsNothing);
      expect(find.textContaining('— → bad'), findsNWidgets(3));
      expect(find.textContaining('bad4 → $_oldVersion · 되돌림'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('engine-history')));
      expect(_enabled(tester, _apply), isTrue);
      expect(_enabled(tester, _rollback), isTrue);

      await _tap(tester, find.byKey(_auto));
      expect(hub.autoValues, [true]);
      expect(tester.widget<SwitchListTile>(find.byKey(_auto)).value, isTrue);
      final reads = hub.reads;
      await _tap(tester, find.byKey(_check));
      expect(hub.checks, 1);
      expect(hub.reads, greaterThan(reads));
      final immediateReads = hub.reads;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(hub.reads, greaterThan(immediateReads));
      await _close(tester);
    },
  );

  testWidgets(
    'apply confirms, disables controls during testing, and polls watching until settled',
    (tester) async {
      final hub = _FakeHub();
      await _open(tester, hub);
      await _tap(tester, find.byKey(_apply));
      expect(find.text(_restartWarning), findsOneWidget);
      expect(hub.applied, isEmpty);
      await _tap(tester, find.widgetWithText(FilledButton, '엔진 적용').last);
      expect(hub.applied, [_newVersion]);
      expect(find.text('상태  시험 중 (녹화 데이터로 자체 시험)'), findsOneWidget);
      for (final key in [_check, _apply, _rollback]) {
        expect(_enabled(tester, key), isFalse);
      }
      expect(
        tester.widget<SwitchListTile>(find.byKey(_auto)).onChanged,
        isNull,
      );
      final testingReads = hub.reads;
      await _tap(tester, find.byKey(_dashboardTile));
      expect(find.byKey(_auto), findsNothing);
      expect(_tileText(_engineTile, '시험 중'), findsOneWidget);
      hub.snapshot = _snapshot(state: 'watching', active: _newVersion);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(hub.reads, greaterThan(testingReads));
      expect(_tileText(_engineTile, '적용됨 감시 중'), findsOneWidget);
      expect(find.byKey(const ValueKey('auto-update-switch')), findsOneWidget);
      await _tap(tester, find.byKey(_engineTile));
      expect(find.text('상태  적용됨 · 10분간 이상 감시'), findsOneWidget);
      expect(find.textContaining('최신 엔진 사용 중'), findsOneWidget);
      expect(_enabled(tester, _apply), isFalse);
      hub.snapshot = _snapshot(active: _newVersion);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('상태  대기'), findsOneWidget);
      final settledReads = hub.reads;
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      expect(hub.reads, settledReads);
      await _close(tester);
    },
  );

  testWidgets('failed version shows detail and allows a manual retry', (
    tester,
  ) async {
    final hub = _FakeHub()
      ..snapshot = _snapshot(
        state: 'failed',
        failed: [_newVersion],
        detail: '녹화 데이터 시험 실패',
        lastError: '엔진 자체 시험 오류',
      );
    await _open(tester, hub);
    expect(find.text('상태  실패'), findsOneWidget);
    expect(_tileText(_engineTile, '실패'), findsOneWidget);
    expect(find.text('녹화 데이터 시험 실패'), findsOneWidget);
    expect(find.text('마지막 오류  엔진 자체 시험 오류'), findsOneWidget);
    expect(find.text('자체 시험 실패로 자동 적용하지 않음'), findsOneWidget);
    expect(_enabled(tester, _apply), isTrue);
    await _tap(tester, find.byKey(_apply));
    await _tap(tester, find.widgetWithText(FilledButton, '엔진 적용').last);
    expect(hub.applied, [_newVersion]);
    await _close(tester);
  });

  testWidgets(
    'rollback can be canceled or confirmed and displays resulting status',
    (tester) async {
      final hub = _FakeHub()..snapshot = _snapshot(active: _newVersion);
      await _open(tester, hub);
      await _tap(tester, find.byKey(_rollback));
      expect(find.text(_restartWarning), findsOneWidget);
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('취소'),
        ),
      );
      expect(hub.rollbacks, 0);
      await _tap(tester, find.byKey(_rollback));
      await _tap(tester, find.widgetWithText(FilledButton, '되돌리기'));
      expect(hub.rollbacks, 1);
      expect(find.text('상태  이전 엔진으로 되돌림'), findsOneWidget);
      expect(find.text('기본 엔진 (설치 키트)'), findsOneWidget);
      expect(_enabled(tester, _rollback), isFalse);
      await _close(tester);
    },
  );

  testWidgets('overview tiles select only one update panel', (tester) async {
    final hub = _FakeHub()..release = _dashboardRelease;
    await _dashboard(tester, hub, size: const Size(1280, 800));
    await _openUpdatePage(tester);
    expect(
      find.byWidgetPredicate((widget) => widget is SegmentedButton),
      findsNothing,
    );
    expect(_tileText(_dashboardTile, '새 버전 있음'), findsOneWidget);
    expect(_tileText(_engineTile, '새 엔진 있음'), findsOneWidget);
    expect(_tileText(_firmwareTile, '대기'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-app-update')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byType(EngineUpdateCard), findsNothing);
    expect(find.byType(FirmwareRolloutPanel), findsNothing);

    await _tap(tester, find.byKey(_engineTile));
    expect(find.byKey(_apply).hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-app-update')), findsNothing);
    await _tap(tester, find.byKey(_firmwareTile));
    expect(
      find.byKey(const ValueKey('firmware-path')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('firmware-review')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('업데이트 대상 모듈').hitTestable(), findsOneWidget);
    expect(find.byType(EngineUpdateCard), findsNothing);
    await _tap(tester, find.byKey(_dashboardTile));
    expect(
      find.byKey(const ValueKey('settings-app-update')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('업데이트는 [설정 저장]과 별개입니다.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('overview tiles are keyboard-accessible selection buttons', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _dashboard(tester, _FakeHub()..release = _dashboardRelease);
    await _openUpdatePage(tester);

    void expectTile(Key key, {required bool selected, bool? focused}) {
      expect(
        tester.getSemantics(find.byKey(key)),
        isSemantics(
          isButton: true,
          isFocusable: true,
          isSelected: selected,
          isFocused: focused,
          hasTapAction: true,
          isInMutuallyExclusiveGroup: true,
        ),
      );
    }

    await _tap(tester, find.byKey(_dashboardTile));
    expectTile(_dashboardTile, selected: true, focused: true);
    expectTile(_engineTile, selected: false);
    expectTile(_firmwareTile, selected: false);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expectTile(_engineTile, selected: false, focused: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expectTile(_dashboardTile, selected: false);
    expectTile(_engineTile, selected: true, focused: true);
    expect(find.byKey(_apply).hitTestable(), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expectTile(_firmwareTile, selected: false, focused: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expectTile(_engineTile, selected: false);
    expectTile(_firmwareTile, selected: true, focused: true);
    expect(
      find.byKey(const ValueKey('firmware-path')).hitTestable(),
      findsOneWidget,
    );
    await _close(tester);
    semantics.dispose();
  });

  testWidgets(
    'default tab follows rollout, engine activity and release priority',
    (tester) async {
      final hub = _FakeHub()..release = _dashboardRelease;
      await _dashboard(tester, hub);

      Future<void> expectDefault(Key key) async {
        await _openUpdatePage(tester);
        expect(find.byKey(key).hitTestable(), findsOneWidget);
        await _tap(tester, find.byTooltip('전체 설정 닫기'));
      }

      hub.rollout = _runningRollout;
      hub.snapshot = _snapshot(state: 'testing');
      await expectDefault(const ValueKey('firmware-status'));
      hub.rollout = null;
      await expectDefault(_auto);
      hub.snapshot = _snapshot(state: 'watching', active: _newVersion);
      await expectDefault(_auto);
      hub.snapshot = _snapshot();
      await expectDefault(const ValueKey('settings-app-update'));
      await _close(tester);

      final noDashboardRelease = _FakeHub();
      await _dashboard(tester, noDashboardRelease);
      await expectDefault(_auto);
      noDashboardRelease.snapshot = _snapshot(active: _newVersion);
      await expectDefault(const ValueKey('auto-update-switch'));
      await _openUpdatePage(tester);
      expect(_tileText(_dashboardTile, '최신'), findsOneWidget);
      expect(_tileText(_engineTile, '최신'), findsOneWidget);
      await _close(tester);
    },
  );

  for (final size in [const Size(1280, 800), const Size(1920, 1040)]) {
    testWidgets('update tabs fit $size in normal and rollout states', (
      tester,
    ) async {
      final hub = _FakeHub()..release = _dashboardRelease;
      await _dashboard(tester, hub, size: size);
      final dimensions = '${size.width.toInt()}x${size.height.toInt()}';
      Future<void> capture(String name) async {
        for (final tile in [_dashboardTile, _engineTile, _firmwareTile]) {
          expect(find.byKey(tile).hitTestable(), findsOneWidget);
        }
        await _capture(tester, 'update-tabs-$name-$dimensions');
      }

      await _openUpdatePage(tester);
      expect(
        find.byKey(const ValueKey('settings-app-update')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('auto-update-switch')).hitTestable(),
        findsOneWidget,
      );
      await capture('dashboard');
      await _tap(tester, find.byKey(_engineTile));
      for (final key in [
        _check,
        _apply,
        _rollback,
        _auto,
        const ValueKey('engine-history'),
      ]) {
        expect(find.byKey(key).hitTestable(), findsOneWidget);
      }
      await capture('engine');
      await _tap(tester, find.byKey(_firmwareTile));
      expect(
        find.byKey(const ValueKey('firmware-path')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('firmware-review')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('업데이트 대상 모듈').hitTestable(), findsOneWidget);
      await capture('firmware-idle');
      await _tap(tester, find.byTooltip('전체 설정 닫기'));
      hub.rollout = _runningRollout;
      await _openUpdatePage(tester);
      expect(find.text('업데이트 진행 중').hitTestable(), findsOneWidget);
      await capture('firmware-running');
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }
}

Finder _tileText(Key tile, String text) =>
    find.descendant(of: find.byKey(tile), matching: find.text(text));

bool _enabled(WidgetTester tester, Key key) {
  final button = tester.widget(find.byKey(key));
  return switch (button) {
    FilledButton() => button.onPressed != null,
    OutlinedButton() => button.onPressed != null,
    _ => throw StateError('Unexpected button type'),
  };
}

Future<void> _dashboard(
  WidgetTester tester,
  _FakeHub hub, {
  Size size = const Size(1920, 1040),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final controller = DashboardController(
    patientRepository: _Patients(),
    vitalDataService: _Vitals(),
    assignmentStore: _Store(),
    hubClientFactory: (_) => hub,
    clock: () => DateTime(2026, 12, 21, 9, 30),
    updater: _Updater(),
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: _captureKey,
      child: RhcMonitorApp(createController: () => controller),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
}

Future<void> _openUpdatePage(WidgetTester tester) async {
  await _tap(tester, find.text('전체 설정'));
  await _tap(tester, find.byKey(const ValueKey('settings-menu-update')));
}

Future<void> _openSettings(WidgetTester tester) async {
  await _openUpdatePage(tester);
  await _tap(tester, find.byKey(_engineTile));
}

Future<void> _open(WidgetTester tester, _FakeHub hub) async {
  await _dashboard(tester, hub);
  await _openSettings(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (_captureDir == null) return;
  await tester.runAsync(() async {
    final images = tester.elementList(find.byType(Image));
    for (final element in images) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_captureDir${Platform.pathSeparator}$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Map<String, dynamic> _snapshot({
  String? active = _oldVersion,
  String state = 'idle',
  bool auto = false,
  List<String> failed = const [],
  String detail = '',
  String? lastError,
}) => {
  'active': active,
  'previous': null,
  'auto': auto,
  'failed': failed,
  'latest': _newVersion,
  'lastCheck': '2026-12-21 09:30:00',
  'lastError': lastError,
  'status': {'state': state, 'detail': detail, 'at': '2026-12-21 09:30:00'},
  'running': active ?? 'builtin',
  'builtin': {'sha256': '0' * 64},
  'packages': [
    {
      'version': _newVersion,
      'note': '낙상 감지 안정성 개선',
      'published': '2026-12-21T00:00:00Z',
    },
    {
      'version': _oldVersion,
      'note': '기존 엔진',
      'published': '2026-12-20T00:00:00Z',
    },
  ],
  'history': [
    {
      'at': '2026-12-20 14:30:00',
      'from': null,
      'to': _oldVersion,
      'result': 'applied',
    },
  ],
};

class _FakeHub extends HubClient {
  _FakeHub() : super('http://127.0.0.1:1');

  Map<String, dynamic>? snapshot = _snapshot();
  DashboardRelease? release;
  FirmwareRollout? rollout;
  int reads = 0;
  int checks = 0;
  int rollbacks = 0;
  final applied = <String>[];
  final autoValues = <bool>[];

  @override
  Future<EngineInfo?> engineStatus() async {
    reads++;
    return snapshot == null ? null : EngineInfo.fromJson(snapshot!);
  }

  @override
  Future<EngineInfo> setEngineAuto(bool auto) async {
    autoValues.add(auto);
    snapshot!['auto'] = auto;
    return EngineInfo.fromJson(snapshot!);
  }

  @override
  Future<void> checkEngine() async {
    checks++;
  }

  @override
  Future<void> applyEngine(String version) async {
    applied.add(version);
    snapshot = _snapshot(state: 'testing');
  }

  @override
  Future<void> rollbackEngine() async {
    rollbacks++;
    snapshot = _snapshot(
      active: null,
      state: 'rolled back',
      detail: '이전 엔진으로 복구했습니다.',
    );
  }

  @override
  Future<FirmwareRollout?> rolloutStatus() async => rollout;

  @override
  Future<DashboardRelease?> dashboardRelease() async => release;

  @override
  Future<List<HubModule>> modules() async => const [
    HubModule(serial: 'JCC-2026-0001', label: '201-1', online: true),
    HubModule(serial: 'JCC-2026-0002', label: '201-2', online: true),
    HubModule(serial: 'JCC-2026-0003', label: '201-3', online: false),
    HubModule(serial: 'JCC-2026-0004', label: '201-4', online: true),
  ];
}

const _dashboardRelease = DashboardRelease(
  version: '2303e07',
  sha256: 'ab',
  size: 3,
  signature: 'test',
  note: '병상 관제 및 전체 설정 개선',
);

class _Updater extends AppUpdater {
  @override
  String get localVersion => 'ae14c85';

  @override
  bool offers(DashboardRelease? release) => release != null;
}

const _runningRollout = FirmwareRollout(
  state: 'running',
  file: 'radar-fw-2.7.1.bin',
  current: 'JCC-2026-0002',
  modules: [
    RolloutModule(
      serial: 'JCC-2026-0001',
      label: '201-1',
      state: 'confirmed',
      fromBuild: '2.6.0',
      build: '2.7.1',
    ),
    RolloutModule(
      serial: 'JCC-2026-0002',
      label: '201-2',
      state: 'updating',
      sent: 524288,
      total: 2097152,
    ),
    RolloutModule(
      serial: 'JCC-2026-0003',
      label: '201-3',
      state: 'skipped',
      reason: 'offline',
    ),
    RolloutModule(serial: 'JCC-2026-0004', label: '201-4', state: 'pending'),
  ],
);

class _Patients extends PatientRepository {
  @override
  Future<Map<String, List<Bed>>> loadRooms() async => {
    '201': [
      for (var number = 1; number <= 4; number++)
        Bed(
          room: '201',
          bedNo: number,
          name: '예시 환자 $number',
          patientId: 'TEST-$number',
          age: '70',
          gender: '여',
          bloodType: '-',
          disease: '-',
          notes: '-',
        ),
    ],
  };
}

class _Vitals extends VitalDataService {
  @override
  bool get isLive => true;
  @override
  Future<void> preload(
    Iterable<String> room,
    Map<String, List<int>> roomBedNos,
  ) async {}
  @override
  VitalRow? current(String bedLabel, int cursor) => VitalRow(
    heart: 73,
    resp: 17,
    fall: bedLabel == '201-1' ? 1.8 : 0,
    recordedAt: DateTime(2026, 12, 21, 9, 30),
  );
  @override
  List<VitalRow> rowsOf(String bedLabel) => [current(bedLabel, 0)!];
}

class _Store extends AssignmentStore {
  @override
  Future<MonitorSettings?> loadSettings() async =>
      MonitorSettings(hubUrl: 'http://127.0.0.1:1', autoUpdate: false);
  @override
  Future<Map<String, Bed>> load() async => {};
  @override
  Future<List<Map<String, dynamic>>> loadAlertEntries() async => [];
  @override
  Future<void> appendAlertEntries(List<Map<String, dynamic>> entries) async {}
}
