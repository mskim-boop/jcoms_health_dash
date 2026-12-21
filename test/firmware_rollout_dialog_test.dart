// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';
import 'package:rhc_monitor/widgets/dashboard_toolbar.dart';
import 'package:rhc_monitor/widgets/firmware_rollout_dialog.dart';
import 'package:rhc_monitor/widgets/global_settings_dialog.dart';

const _entry = ValueKey('settings-menu-update');
const _firmwareTab = ValueKey('settings-update-overview-firmware');
const _dashboardTab = ValueKey('settings-update-overview-dashboard');
const _runningBadge = ValueKey('settings-firmware-running');
const _path = ValueKey('firmware-path');
const _browse = ValueKey('firmware-find-file');
const _review = ValueKey('firmware-review');
const _confirm = ValueKey('firmware-confirm-start');
const _bin = r'C:\Test\radar-fw-2.7.1.bin';

void main() {
  testWidgets('choosing firmware fills the editable path and enables review', (
    tester,
  ) async {
    final controller = _RolloutController();
    var picks = 0;
    await _dashboard(
      tester,
      controller,
      pickFile: () async {
        picks++;
        return _bin;
      },
    );
    await _openFirmware(tester);
    expect(tester.widget<FilledButton>(find.byKey(_review)).onPressed, isNull);

    await _tap(tester, find.byKey(_browse));
    final field = tester.widget<TextField>(find.byKey(_path));
    expect(picks, 1);
    expect(field.controller!.text, _bin);
    expect(field.enabled, isTrue);
    expect(find.text('선택한 파일  radar-fw-2.7.1.bin'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(_review)).onPressed,
      isNotNull,
    );
    expect(controller.startedPaths, isEmpty);
  });

  testWidgets(
    'canceling the chooser leaves a pasted path and review unchanged',
    (tester) async {
      final controller = _RolloutController();
      await _dashboard(tester, controller, pickFile: () async => null);
      await _openFirmware(tester);
      await tester.enterText(find.byKey(_path), '"$_bin"');
      await tester.pumpAndSettle();

      await _tap(tester, find.byKey(_browse));
      final field = tester.widget<TextField>(find.byKey(_path));
      expect(field.controller!.text, '"$_bin"');
      expect(
        tester.widget<FilledButton>(find.byKey(_review)).onPressed,
        isNotNull,
      );
      expect(controller.startedPaths, isEmpty);
    },
  );

  testWidgets('a running firmware rollout cannot open the file picker', (
    tester,
  ) async {
    final controller = _RolloutController()..snapshot = _running;
    await _dashboard(
      tester,
      controller,
      pickFile: () async {
        fail('A running rollout must not invoke the picker.');
      },
    );
    await _openFirmware(tester);
    expect(find.byKey(_browse), findsNothing);
    expect(find.byKey(_path), findsNothing);
    expect(find.text('업데이트 진행 중'), findsOneWidget);
  });

  testWidgets(
    'dashboard confirms the file and count before starting; polls and summarizes',
    (tester) async {
      final controller = _RolloutController();
      await _dashboard(tester, controller);
      await _openFirmware(tester);

      expect(find.textContaining('허브 등록 모듈 5개 · 접속 중 4개'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(_review)).onPressed,
        isNull,
      );
      await tester.enterText(find.byKey(_path), r'C:\Test\radar-fw.txt');
      await tester.pump();
      expect(find.text('.bin 파일 경로를 입력해 주세요.'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(_review)).onPressed,
        isNull,
      );
      await tester.enterText(find.byKey(_path), '"$_bin"');
      await tester.pump();
      expect(find.text('선택한 파일  radar-fw-2.7.1.bin'), findsOneWidget);

      await _tap(tester, find.byKey(_review));
      expect(find.text('병원 전체 펌웨어를 업데이트할까요?'), findsOneWidget);
      expect(find.textContaining('병원 전체 모듈 5개'), findsOneWidget);
      expect(find.textContaining('약 1분 동안 측정을 멈춥니다'), findsOneWidget);
      expect(find.text('radar-fw-2.7.1.bin'), findsOneWidget);
      expect(controller.startedPaths, isEmpty);
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('취소'),
        ),
      );
      expect(controller.startedPaths, isEmpty);
      await _tap(tester, find.byKey(_review));
      await _tap(tester, find.byKey(_confirm));

      expect(controller.startedPaths, [_bin]);
      expect(find.text('업데이트 진행 중'), findsOneWidget);
      expect(find.text('2 / 5개 처리'), findsOneWidget);
      expect(find.text('302-2 · JCC-2026-0002'), findsOneWidget);
      expect(find.text('524,288 / 2,097,152 바이트 · 25%'), findsOneWidget);
      final scroll = find.descendant(
        of: find.byType(FirmwareRolloutPanel),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('모듈별 상태'),
        140,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('2.6.0 → 2.7.1'), findsWidgets);
      expect(find.text('대기'), findsWidgets);
      expect(find.text('건너뜀'), findsOneWidget);
      expect(find.text('연결 안 됨'), findsOneWidget);
      expect(find.text('미설치'), findsWidgets);
      expect(find.byKey(_review), findsNothing);

      controller.snapshot = _stopped;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('업데이트 중단'),
        -120,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('업데이트 중단'), findsOneWidget);
      for (final text in ['완료 1', '건너뜀 1', '실패·되돌림 1', '시작 안 함 2']) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.textContaining('확인 응답이 없어 되돌렸습니다.'), findsWidgets);
      expect(find.textContaining('시작하지 않은 모듈은 변경하지 않았으며'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('되돌림'),
        160,
        scrollable: scroll,
      );
      expect(find.text('되돌림'), findsOneWidget);
      expect(find.text('다른 업데이트 준비'), findsOneWidget);
      expect(controller.startedPaths, [_bin]);
    },
  );

  testWidgets(
    'reopening picks up a running job and polling resumes after a connection error',
    (tester) async {
      final controller = _RolloutController()..snapshot = _running;
      await _dashboard(tester, controller);
      await _openFirmware(tester);
      expect(find.text('업데이트 진행 중'), findsOneWidget);
      expect(find.byKey(_review), findsNothing);
      await _tap(tester, find.byTooltip('전체 설정 닫기'));

      final before = controller.statusCalls;
      await tester.pump(const Duration(seconds: 2));
      expect(controller.statusCalls, before);
      await _openFirmware(tester);
      expect(controller.statusCalls, greaterThan(before));
      expect(find.text('업데이트 진행 중'), findsOneWidget);
      expect(controller.startedPaths, isEmpty);

      controller.readError = StateError('허브에 잠시 연결할 수 없습니다.');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('마지막으로 받은 진행 상태'), findsOneWidget);
      expect(find.text('업데이트 진행 중'), findsOneWidget);
      controller.readError = null;
      controller.snapshot = const FirmwareRollout(
        state: 'done',
        file: _bin,
        modules: [_confirmed],
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('업데이트 완료'), findsOneWidget);
      expect(find.text('완료 1'), findsOneWidget);
      expect(find.textContaining('마지막으로 받은 진행 상태'), findsNothing);
    },
  );

  testWidgets(
    'an update started elsewhere during confirmation is displayed, not restarted',
    (tester) async {
      final controller = _RolloutController();
      await _dashboard(tester, controller);
      await _openFirmware(tester);
      await tester.enterText(find.byKey(_path), _bin);
      await tester.pump();
      await _tap(tester, find.byKey(_review));
      controller.snapshot = _running;
      await _tap(tester, find.byKey(_confirm));
      expect(controller.startedPaths, isEmpty);
      expect(find.text('업데이트 진행 중'), findsOneWidget);
      expect(find.byKey(_review), findsNothing);
    },
  );

  testWidgets('hub errors are shown and only a known status allows retry', (
    tester,
  ) async {
    final controller = _RolloutController()
      ..readError = StateError('업데이트 상태를 확인할 수 없습니다.');
    await _dashboard(tester, controller);
    await _openFirmware(tester);
    expect(find.text('업데이트 상태를 확인할 수 없습니다.'), findsOneWidget);
    await tester.enterText(find.byKey(_path), _bin);
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(_review)).onPressed, isNull);
    controller.readError = null;
    await _tap(tester, find.text('상태 다시 확인'));
    controller.startError = StateError('펌웨어 파일을 찾을 수 없습니다.');
    await _tap(tester, find.byKey(_review));
    await _tap(tester, find.byKey(_confirm));
    expect(find.text('펌웨어 파일을 찾을 수 없습니다.'), findsOneWidget);
    expect(controller.startedPaths, [_bin]);
  });

  testWidgets('compact dashboard exposes firmware only inside settings', (
    tester,
  ) async {
    final controller = _RolloutController();
    await _dashboard(tester, controller, size: const Size(1024, 720));
    expect(
      find.byKey(const ValueKey('dashboard-firmware-update')),
      findsNothing,
    );
    expect(find.byTooltip('펌웨어 업데이트'), findsNothing);
    await _openFirmware(tester);
    expect(find.widgetWithText(TextButton, '업데이트'), findsOneWidget);
    expect(find.byKey(_dashboardTab).hitTestable(), findsOneWidget);
    expect(find.byKey(_firmwareTab).hitTestable(), findsOneWidget);
    expect(find.text('대시보드 프로그램'), findsNothing);
    await tester.ensureVisible(find.byKey(_path));
    await tester.pumpAndSettle();
    expect(find.byKey(_path).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('firmware rollout keeps polling while another tab is selected', (
    tester,
  ) async {
    final controller = _RolloutController()..snapshot = _running;
    await _dashboard(tester, controller, size: const Size(1280, 800));
    await _tap(tester, find.text('전체 설정'));
    await _tap(tester, find.byKey(_entry));
    expect(
      find.byKey(const ValueKey('firmware-status')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('진행 중 2/5'), findsOneWidget);

    await _tap(tester, find.byKey(_dashboardTab));
    expect(
      find.byKey(const ValueKey('auto-update-switch')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('firmware-status')), findsNothing);
    final calls = controller.statusCalls;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(controller.statusCalls, greaterThan(calls));
    expect(
      find.byKey(const ValueKey('auto-update-switch')).hitTestable(),
      findsOneWidget,
    );
    controller.snapshot = _stopped;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('마지막 결과 · 중단'), findsOneWidget);
    await _tap(tester, find.byKey(_firmwareTab));
    expect(find.text('업데이트 중단'), findsOneWidget);
    expect(controller.startedPaths, isEmpty);
  });

  testWidgets('the menu tracks a running job across sections without saving', (
    tester,
  ) async {
    final controller = _RolloutController()..snapshot = _running;
    await _dashboard(tester, controller, size: const Size(1024, 720));
    await _tap(tester, find.text('전체 설정'));
    expect(find.byKey(_runningBadge).hitTestable(), findsOneWidget);
    await _tap(tester, find.byKey(_entry));
    await _tap(tester, find.byKey(const ValueKey('settings-menu-hospital')));
    expect(find.byKey(_runningBadge).hitTestable(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('firmware-status')).hitTestable(),
      findsNothing,
    );
    expect(find.text('병원 정보 및 병상 구성'), findsOneWidget);

    controller.snapshot = _stopped;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(_runningBadge), findsNothing);
    await _tap(tester, find.byKey(_entry));
    expect(find.text('업데이트 중단'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'recorded playback explains why rollout is unavailable without calling the hub',
    (tester) async {
      final controller = _RolloutController(live: false);
      await _dashboard(tester, controller);
      await _openFirmware(tester);
      expect(find.textContaining('실시간 레이더 데이터를 켜 주세요.'), findsOneWidget);
      expect(find.byKey(_review), findsNothing);
      expect(controller.statusCalls, 0);
    },
  );
}

Future<void> _dashboard(
  WidgetTester tester,
  _RolloutController controller, {
  Size size = const Size(1920, 1040),
  FirmwareFilePicker? pickFile,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<DashboardController>.value(
      value: controller,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: DashboardToolbar(
                onAlerts: () {},
                onSettings: () => showGlobalSettings(
                  context,
                  controller,
                  pickFirmwareFile: pickFile,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _openFirmware(WidgetTester tester) async {
  await _tap(tester, find.text('전체 설정'));
  await _tap(tester, find.byKey(_entry));
  await _tap(tester, find.byKey(_firmwareTab));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

const _confirmed = RolloutModule(
  serial: 'JCC-2026-0001',
  label: '302-1',
  state: 'confirmed',
  fromBuild: '2.6.0',
  build: '2.7.1',
);
const _offline = RolloutModule(
  serial: 'JCC-2026-0003',
  state: 'skipped',
  reason: 'offline',
);
const _running = FirmwareRollout(
  state: 'running',
  file: _bin,
  current: 'JCC-2026-0002',
  modules: [
    _confirmed,
    RolloutModule(
      serial: 'JCC-2026-0002',
      label: '302-2',
      state: 'updating',
      fromBuild: '2.6.0',
      build: '2.7.1',
      sent: 524288,
      total: 2097152,
    ),
    _offline,
    RolloutModule(serial: 'JCC-2026-0004', label: '302-4', state: 'pending'),
    RolloutModule(serial: 'JCC-2026-0005', state: 'pending'),
  ],
);
const _stopped = FirmwareRollout(
  state: 'stopped',
  file: _bin,
  error: '확인 응답이 없어 되돌렸습니다.',
  modules: [
    _confirmed,
    RolloutModule(
      serial: 'JCC-2026-0002',
      label: '302-2',
      state: 'rolled_back',
      reason: '확인 응답이 없어 되돌렸습니다.',
      fromBuild: '2.6.0',
      build: '2.7.1',
    ),
    _offline,
    RolloutModule(
      serial: 'JCC-2026-0004',
      label: '302-4',
      state: 'not_started',
    ),
    RolloutModule(serial: 'JCC-2026-0005', state: 'not_started'),
  ],
);

class _RolloutController extends DashboardController {
  _RolloutController({this.live = true});

  final bool live;
  FirmwareRollout? snapshot;
  StateError? readError;
  StateError? startError;
  int statusCalls = 0;
  final startedPaths = <String>[];

  @override
  bool get isLive => live;
  @override
  List<HubModule> get modules => const [
    HubModule(serial: 'JCC-2026-0001', label: '302-1', online: true),
    HubModule(serial: 'JCC-2026-0002', label: '302-2', online: true),
    HubModule(serial: 'JCC-2026-0003', online: false),
    HubModule(serial: 'JCC-2026-0004', label: '302-4', online: true),
    HubModule(serial: 'JCC-2026-0005', online: true),
  ];

  @override
  Future<FirmwareRollout?> firmwareRolloutStatus() async {
    statusCalls++;
    if (readError case final error?) throw error;
    return snapshot;
  }

  @override
  Future<FirmwareRollout> startFirmwareRollout(String path) async {
    startedPaths.add(path);
    if (startError case final error?) throw error;
    return snapshot = _running;
  }
}
