import 'dart:async';

// Uses the same Material widgets as the production dialog.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';
import 'package:rhc_monitor/theme/app_theme.dart';
import 'package:rhc_monitor/widgets/module_wifi_dialog.dart';

const a = 'HRS-2026-0001';
const b = 'HRS-2026-0002';

ModuleWifi wifi(
  String serial,
  String state, {
  String? reason,
  bool online = true,
}) => ModuleWifi(
  serial: serial,
  wantedState: state,
  wantedDetail: reason,
  online: online,
  ssid: 'Ward Main',
  rssi: -70,
  wantedNetworks: const [
    WifiNetwork(ssid: 'Ward Main', password: 'set'),
    WifiNetwork(ssid: 'Visitor', password: 'open'),
  ],
);

class WifiController extends DashboardController {
  final current = {a: wifi(a, 'applied'), b: wifi(b, 'pending', online: false)};
  final calls = <(List<String>, List<Map<String, dynamic>>)>[];
  int allReads = 0;
  int reads = 0;
  final scanCalls = <String>[];
  Future<List<ScannedWifi>> Function(String)? scanResponse;

  @override
  Future<List<ScannedWifi>> scanModuleWifi(String serial) async {
    scanCalls.add(serial);
    return await (scanResponse?.call(serial) ??
        Future.value(const <ScannedWifi>[]));
  }

  @override
  Future<ModuleWifi> moduleWifi(String serial) async {
    reads++;
    return current[serial]!;
  }

  @override
  Future<List<ModuleWifi>> allModuleWifi() async {
    allReads++;
    return current.values.toList();
  }

  @override
  Future<List<ModuleWifi>> setModuleWifi(
    List<String> serials,
    List<WifiNetworkInput> networks,
  ) async {
    calls.add((serials.toList(), networks.map((n) => n.toJson()).toList()));
    return [
      for (final serial in serials) current[serial] = wifi(serial, 'applying'),
    ];
  }
}

Finder key(String key) => find.byKey(ValueKey(key));

Future<void> mount(WidgetTester tester, Widget child) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1920, 1040);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String label) async {
  await tester.tap(key(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'scan fills an empty row, marks current and saved SSIDs, and leaves save untouched',
    (tester) async {
      final response = Completer<List<ScannedWifi>>();
      final fake = WifiController()..scanResponse = (_) => response.future;
      await mount(
        tester,
        ModuleWifiEditor(
          controller: fake,
          serials: const [a],
          targetLabel: '302-1',
        ),
      );
      await tap(tester, 'wifi-add');
      await tester.tap(key('wifi-scan'));
      await tester.pump();
      expect(key('wifi-scan-progress'), findsOneWidget);
      expect(find.textContaining('약 5초'), findsOneWidget);
      expect(tester.widget<FilledButton>(key('wifi-scan')).onPressed, isNull);
      expect(fake.scanCalls, [a]);

      response.complete([
        const ScannedWifi(
          ssid: 'Ward Main',
          rssi: -58,
          channel: 6,
          secured: true,
        ),
        const ScannedWifi(
          ssid: 'Open Trial',
          rssi: -67,
          channel: 1,
          secured: false,
        ),
        const ScannedWifi(
          ssid: 'Ward Main',
          rssi: -73,
          channel: 11,
          secured: true,
        ),
        for (var i = 0; i < 14; i++)
          ScannedWifi(
            ssid: 'Sample ${i + 1}',
            rssi: -74 - i,
            channel: 1,
            secured: true,
          ),
      ]);
      await tester.pumpAndSettle();
      final current = key('wifi-scan-result-Ward Main');
      expect(current, findsOneWidget);
      expect(
        find.descendant(of: current, matching: find.text('연결 중')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: current, matching: find.text('목록에 있음')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: current, matching: find.text('-58 dBm · 강함')),
        findsOneWidget,
      );
      expect(find.textContaining('검색 결과 16개'), findsOneWidget);

      await tap(tester, 'wifi-scan-result-Ward Main');
      expect(find.text('이미 목록에 있는 Wi-Fi입니다.'), findsOneWidget);
      await tap(tester, 'wifi-scan-result-Open Trial');
      expect(
        tester.widget<TextFormField>(key('wifi-ssid-2')).controller!.text,
        'Open Trial',
      );
      expect(tester.widget<Checkbox>(key('wifi-open-2')).value, isTrue);
      expect(key('wifi-ssid-3'), findsNothing);
      expect(find.textContaining('3순위에 추가했습니다'), findsOneWidget);
      expect(fake.calls, isEmpty);
      final editorScroll = Scrollable.of(tester.element(key('wifi-ssid-2')));
      final resultScroll = tester.state<ScrollableState>(
        find.descendant(
          of: key('wifi-scan-results'),
          matching: find.byType(Scrollable),
        ),
      );
      expect(editorScroll.position.maxScrollExtent, 0);
      expect(resultScroll.position.maxScrollExtent, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'secured selection appends and focuses its password, then blocks a fourth network',
    (tester) async {
      final fake = WifiController()
        ..scanResponse = (_) async => const [
          ScannedWifi(ssid: 'Ward Blue', rssi: -63, channel: 11, secured: true),
          ScannedWifi(ssid: 'Fourth AP', rssi: -70, channel: 6, secured: false),
        ];
      await mount(
        tester,
        ModuleWifiEditor(
          controller: fake,
          serials: const [a],
          targetLabel: '302-1',
        ),
      );
      await tap(tester, 'wifi-scan');
      await tap(tester, 'wifi-scan-result-Ward Blue');
      expect(
        tester.widget<TextFormField>(key('wifi-ssid-2')).controller!.text,
        'Ward Blue',
      );
      expect(tester.widget<Checkbox>(key('wifi-open-2')).value, isFalse);
      final password = find.descendant(
        of: key('wifi-password-2'),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(password).focusNode.hasFocus, isTrue);
      await tap(tester, 'wifi-scan-result-Fourth AP');
      expect(find.textContaining('최대 3개까지 추가할 수 있습니다'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(key('wifi-ssid-2')).controller!.text,
        'Ward Blue',
      );
      expect(fake.calls, isEmpty);
    },
  );

  testWidgets(
    'scan failure shows the Korean cause and supports retry with no results',
    (tester) async {
      final fake = WifiController()
        ..scanResponse = (_) async => throw StateError('모듈이 연결되어 있지 않습니다.');
      await mount(
        tester,
        ModuleWifiEditor(
          controller: fake,
          serials: const [a],
          targetLabel: '302-1',
        ),
      );
      await tap(tester, 'wifi-scan');
      expect(
        tester.widget<Text>(key('wifi-scan-error')).data,
        '모듈이 연결되어 있지 않습니다.',
      );
      expect(find.text('다시 검색'), findsOneWidget);
      fake.scanResponse = (_) async =>
          throw StateError('허브 요청 실패 (400): module: WIFI_SCAN_FAILED');
      await tap(tester, 'wifi-scan');
      expect(
        tester.widget<Text>(key('wifi-scan-error')).data,
        HubClient.explainHubError('WIFI_SCAN_FAILED'),
      );
      expect(find.textContaining('WIFI_SCAN_FAILED'), findsNothing);
      fake.scanResponse = (_) async => [];
      await tap(tester, 'wifi-scan');
      expect(key('wifi-scan-error'), findsNothing);
      expect(find.textContaining('검색된 Wi-Fi가 없습니다'), findsOneWidget);
      expect(fake.scanCalls, [a, a, a]);
      expect(fake.calls, isEmpty);
    },
  );

  testWidgets(
    'editor seeds password metadata, reorders, and only saves after explicit confirmation',
    (tester) async {
      final fake = WifiController();
      await mount(
        tester,
        ModuleWifiEditor(
          controller: fake,
          serials: const [a],
          targetLabel: '302-1',
        ),
      );
      expect(find.text('암호 상태 · 저장됨'), findsOneWidget);
      expect(find.text('암호 상태 · 없음'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(key('wifi-password-0')).controller!.text,
        isEmpty,
      );
      final editable = find.descendant(
        of: key('wifi-password-0'),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(editable).obscureText, isTrue);
      await tap(tester, 'wifi-add');
      await tester.enterText(key('wifi-ssid-2'), 'Recovery Hotspot');
      await tester.enterText(key('wifi-password-2'), 'A synthetic pass');
      await tester.tap(find.byTooltip('위로').at(2));
      await tester.pumpAndSettle();

      await tap(tester, 'wifi-save');
      expect(fake.calls, isEmpty);
      expect(find.textContaining('120초'), findsOneWidget);
      expect(find.textContaining('1~2분'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(fake.calls, isEmpty);
      await tap(tester, 'wifi-save');
      await tap(tester, 'wifi-confirm-save');
      expect(fake.calls.single.$1, [a]);
      expect(fake.calls.single.$2, [
        {'ssid': 'Ward Main'},
        {'ssid': 'Recovery Hotspot', 'password': 'A synthetic pass'},
        {'ssid': 'Visitor', 'password': ''},
      ]);
      expect(find.text('적용 중'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(key('wifi-password-0')).controller!.text,
        isEmpty,
      );

      fake.current[a] = wifi(a, 'failed', reason: 'WIFI_NETS_UNKNOWN_PASSWORD');
      final reads = fake.reads;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(fake.reads, greaterThan(reads));
      expect(find.text('실패'), findsOneWidget);
      expect(find.textContaining('암호를 입력해 다시 저장'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(fake.calls, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'bare module uses current SSID with keep and rejects invalid or duplicate entries',
    (tester) async {
      final fake = WifiController();
      fake.current[a] = const ModuleWifi(
        serial: a,
        online: true,
        ssid: 'Existing',
      );
      await mount(
        tester,
        ModuleWifiEditor(
          controller: fake,
          serials: const [a],
          targetLabel: '302-1',
        ),
      );
      expect(
        tester.widget<TextFormField>(key('wifi-ssid-0')).controller!.text,
        'Existing',
      );
      expect(find.text('암호 상태 · 유지'), findsOneWidget);
      await tap(tester, 'wifi-add');
      await tester.enterText(key('wifi-ssid-1'), 'Existing');
      await tester.enterText(key('wifi-password-1'), 'short');
      await tap(tester, 'wifi-save');
      expect(find.text('같은 SSID는 한 번만 추가할 수 있습니다.'), findsNWidgets(2));
      expect(find.textContaining('64자리 16진수'), findsOneWidget);
      expect(fake.calls, isEmpty);
      await tester.tap(find.byTooltip('삭제').last);
      await tester.pumpAndSettle();
      expect(key('wifi-ssid-1'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('four RSSI boundaries and unavailable signal', (tester) async {
    await mount(
      tester,
      const Column(
        children: [
          ModuleWifiSignal(rssi: -60),
          ModuleWifiSignal(rssi: -70),
          ModuleWifiSignal(rssi: -80),
          ModuleWifiSignal(rssi: -81),
          ModuleWifiSignal(rssi: null),
        ],
      ),
    );
    expect(key('wifi-bars-4'), findsOneWidget);
    expect(key('wifi-bars-3'), findsOneWidget);
    expect(key('wifi-bars-2'), findsOneWidget);
    expect(key('wifi-bars-1'), findsOneWidget);
    expect(find.text('-60 dBm · 강함'), findsOneWidget);
    expect(find.text('-70 dBm · 보통'), findsOneWidget);
    expect(find.text('-80 dBm · 약함'), findsOneWidget);
    expect(find.text('-81 dBm · 매우 약함'), findsOneWidget);
    expect(find.text('신호 없음'), findsOneWidget);
  });

  testWidgets(
    'summary polls only while Wi-Fi changes and shows offline failure',
    (tester) async {
      final fake = WifiController();
      fake.current[a] = wifi(a, 'pending', online: false);
      await mount(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 283,
            child: ModuleWifiSummary(
              controller: fake,
              serial: a,
              bed: '302-1',
              active: true,
              enabled: true,
            ),
          ),
        ),
      );
      expect(find.text('대기'), findsOneWidget);
      expect(find.text('신호 없음'), findsOneWidget);
      fake.current[a] = wifi(a, 'failed', reason: 'reverted');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text('실패'), findsOneWidget);
      expect(find.textContaining('이전 Wi-Fi 설정으로 돌아갔습니다'), findsOneWidget);
      final reads = fake.reads;
      await tester.pump(const Duration(seconds: 2));
      expect(fake.reads, reads);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'batch applies a single ordered list to selected modules and polls mixed outcomes',
    (tester) async {
      final fake = WifiController();
      await mount(tester, ModuleWifiBatchDialog(controller: fake));
      expect(find.text('Ward Main · 오프라인'), findsOneWidget);
      expect(find.text('신호 없음'), findsOneWidget);
      await tap(tester, 'wifi-select-$a');
      await tap(tester, 'wifi-select-$b');
      await tap(tester, 'wifi-batch-apply');
      await tester.enterText(key('wifi-ssid-0'), 'New Main');
      await tap(tester, 'wifi-open-0');
      await tap(tester, 'wifi-save');
      expect(fake.calls, isEmpty);
      await tap(tester, 'wifi-confirm-save');
      expect(fake.calls.single.$1, [a, b]);
      expect(fake.calls.single.$2, [
        {'ssid': 'New Main', 'password': ''},
      ]);
      expect(find.text('적용 중'), findsNWidgets(2));
      fake.current[a] = wifi(a, 'applied');
      fake.current[b] = wifi(
        b,
        'failed',
        reason: 'firmware has no Wi-Fi list support',
      );
      final reads = fake.allReads;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(fake.allReads, greaterThan(reads));
      expect(find.text('적용됨'), findsOneWidget);
      expect(find.text('실패'), findsOneWidget);
      expect(find.textContaining('펌웨어를 업데이트'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
