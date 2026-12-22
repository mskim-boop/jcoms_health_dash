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
import 'package:rhc_monitor/theme/app_theme.dart';

const _warning = '시연·시험용입니다. 실제 병동에서는 1단계를 사용하세요.';
const _unsupported = '이 허브는 낙상 민감도를 지원하지 않습니다 (허브 업데이트 필요)';
const _capture = ValueKey('fall-level-capture');
final _captureDir = Platform.environment['FALL_LEVEL_CAPTURE_DIR'];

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

  testWidgets('loads on opening, stages a selection, saves, and reloads', (
    tester,
  ) async {
    final hub = _FakeHub(2);
    await _open(tester, hub);
    expect(hub.reads, 1);
    expect(_selected(tester), 2);
    expect(find.text(_warning), findsNothing);
    await _tap(tester, _level(3));
    expect(_selected(tester), 3);
    expect(find.text(_warning), findsOneWidget);
    expect(
      tester.widget<Text>(find.text(_warning)).style?.color,
      AppColors.statusOrange,
    );
    expect(hub.writes, isEmpty);
    expect(find.text('1개 메뉴에 저장하지 않은 변경사항이 있습니다.'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-dirty-alert')), findsOneWidget);
    await _tap(tester, _level(4));
    expect(find.text(_warning), findsOneWidget);
    await _tap(tester, _level(1));
    expect(find.text(_warning), findsNothing);
    await _tap(tester, _level(2));
    expect(find.byKey(const ValueKey('settings-dirty-alert')), findsNothing);
    await _tap(tester, _level(4));
    await _tap(tester, find.text('설정 저장'));
    expect(hub.writes, [4]);
    expect(find.byType(Dialog), findsNothing);
    await _tap(tester, find.text('전체 설정'));
    expect(hub.reads, 2);
    await _tap(tester, find.byKey(const ValueKey('settings-menu-alert')));
    await _scrollToCard(tester);
    expect(_selected(tester), 4);
    expect(find.text(_warning), findsOneWidget);
    await _tap(tester, find.text('설정 저장'));
    expect(hub.writes, [4]);
    await _dispose(tester);
  });

  testWidgets(
    'older hub disables all options and ordinary settings still save',
    (tester) async {
      final hub = _FakeHub(null);
      await _open(tester, hub);
      expect(find.text(_unsupported), findsOneWidget);
      for (var level = 1; level <= 4; level++) {
        expect(
          tester.widget<RadioListTile<int>>(_level(level)).enabled,
          isFalse,
        );
      }
      expect(_selected(tester), isNull);
      await _tap(tester, find.text('설정 저장'));
      expect(hub.writes, isEmpty);
      expect(find.byType(Dialog), findsNothing);
      await _dispose(tester);
    },
  );

  testWidgets('refusal keeps selection dirty and shows an error until retry', (
    tester,
  ) async {
    final hub = _FakeHub(1)..refuse = true;
    await _open(tester, hub);
    await _tap(tester, _level(4));
    await _tap(tester, find.byKey(const ValueKey('settings-menu-hospital')));
    await _tap(tester, find.text('설정 저장'));
    expect(find.text('허브가 낙상 민감도 설정을 거부했습니다.'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-dirty-alert')), findsOneWidget);
    await _scrollToCard(tester);
    expect(_selected(tester), 4);
    expect(hub.level, 1);
    hub.refuse = false;
    await _tap(tester, find.text('설정 저장'));
    expect(hub.writes, [4, 4]);
    expect(hub.level, 4);
    expect(find.byType(Dialog), findsNothing);
    await _dispose(tester);
  });

  testWidgets('discarding an edited fall level sends no POST', (tester) async {
    final hub = _FakeHub(1);
    await _open(tester, hub);
    await _tap(tester, _level(3));
    await _tap(tester, find.text('취소'));
    expect(find.text('저장하지 않은 변경사항'), findsOneWidget);
    await _tap(tester, find.text('저장하지 않고 닫기'));
    expect(hub.writes, isEmpty);
    expect(hub.level, 1);
    await _dispose(tester);
  });

  testWidgets('does not apply a staged level to a different hub', (
    tester,
  ) async {
    final hub = _FakeHub(1);
    await _open(tester, hub);
    await _tap(tester, _level(2));
    await _tap(tester, find.byKey(const ValueKey('settings-menu-hub')));
    await tester.enterText(
      find.byKey(const ValueKey('hub-url')),
      'http://127.0.0.1:2',
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('설정 저장'));
    expect(find.textContaining('낙상 민감도는 현재 연결된 허브의 설정입니다.'), findsOneWidget);
    expect(hub.writes, isEmpty);
    expect(find.text('2개 메뉴에 저장하지 않은 변경사항이 있습니다.'), findsOneWidget);
    await _dispose(tester);
  });

  for (final size in [const Size(1366, 768), const Size(1920, 1080)]) {
    testWidgets(
      'fall level card at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        final hub = _FakeHub(1);
        await _open(tester, hub, size: size);
        await _revealCard(tester);
        expect(_level(1).hitTestable(), findsOneWidget);
        expect(_level(4).hitTestable(), findsOneWidget);
        await _screenshot(tester, size, 1);
        await _tap(tester, _level(4));
        await _revealCard(tester);
        expect(find.text(_warning).hitTestable(), findsOneWidget);
        await _screenshot(tester, size, 4);
        expect(tester.takeException(), isNull);
        await _dispose(tester);
      },
    );
  }
}

Finder _level(int level) => find.byKey(ValueKey('fall-level-$level'));

int? _selected(WidgetTester tester) =>
    tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  _FakeHub hub, {
  Size size = const Size(1366, 768),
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
    clock: () => DateTime(2026, 12, 22, 9, 30),
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: _capture,
      child: RhcMonitorApp(createController: () => controller),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, find.text('전체 설정'));
  expect(hub.reads, 1);
  await _tap(tester, find.byKey(const ValueKey('settings-menu-alert')));
  // The 심박 보정 card sits above this one, so the lazy list builds it only once scrolled to.
  await _scrollToCard(tester);
}

Future<void> _scrollToCard(WidgetTester tester) async {
  if (_level(4).evaluate().isNotEmpty) {
    await tester.ensureVisible(_level(4));
    await tester.pumpAndSettle();
    return;
  }
  // The page list, not the text field's own Scrollable inside range-0-0.
  await tester.scrollUntilVisible(
    _level(4),
    250,
    scrollable: find
        .ancestor(of: find.text('심박 보정'), matching: find.byType(Scrollable))
        .first,
  );
  await tester.pumpAndSettle();
}

Future<void> _revealCard(WidgetTester tester) async {
  final last = find.text(_warning).evaluate().isEmpty
      ? _level(4)
      : find.text(_warning);
  await tester.ensureVisible(last);
  await tester.pumpAndSettle();
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
}

Future<void> _screenshot(WidgetTester tester, Size size, int level) async {
  if (_captureDir == null) return;
  await tester.runAsync(() async {
    for (final element in tester.elementList(find.byType(Image))) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_capture),
    );
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final name =
          'fall-level-${size.width.toInt()}x${size.height.toInt()}-$level.png';
      await File(
        '$_captureDir${Platform.pathSeparator}$name',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

class _FakeHub extends HubClient {
  _FakeHub(this.level) : super('http://127.0.0.1:1');

  int? level;
  int reads = 0;
  bool refuse = false;
  final writes = <int>[];

  @override
  Future<int?> fallLevel() async {
    reads++;
    return level;
  }

  @override
  Future<int> setFallLevel(int value) async {
    writes.add(value);
    if (refuse) throw StateError('허브가 낙상 민감도 설정을 거부했습니다.');
    level = value;
    return value;
  }

  @override
  Future<List<HubModule>> modules() async => [];

  @override
  Future<DashboardRelease?> dashboardRelease() async => null;
}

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
    Iterable<String> rooms,
    Map<String, List<int>> layout,
  ) async {}

  @override
  VitalRow? current(String bedLabel, int cursor) => VitalRow(
    heart: 73,
    resp: 17,
    fall: 0,
    recordedAt: DateTime(2026, 12, 22, 9, 30),
  );

  @override
  List<VitalRow> rowsOf(String bedLabel) => [current(bedLabel, 0)!];
}

class _Store extends AssignmentStore {
  MonitorSettings settings = MonitorSettings(
    hubUrl: 'http://127.0.0.1:1',
    autoUpdate: false,
  );

  @override
  Future<MonitorSettings?> loadSettings() async => settings;

  @override
  Future<void> saveSettings(MonitorSettings value) async => settings = value;

  @override
  Future<Map<String, Bed>> load() async => {};

  @override
  Future<List<Map<String, dynamic>>> loadAlertEntries() async => [];

  @override
  Future<void> appendAlertEntries(List<Map<String, dynamic>> entries) async {}
}
