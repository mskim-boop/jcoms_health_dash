// Uses the same theme as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';
import 'package:rhc_monitor/theme/app_theme.dart';
import 'package:rhc_monitor/widgets/module_hub_address_dialog.dart';

const a = 'HRS-2026-0001';
const b = 'HRS-2026-0002';
const existing = '192.0.2.1:55011';
const refused = '192.0.2.88';

ModuleHubAddress address(
  String serial, {
  String? status,
  String? reason,
  String? target,
  bool online = true,
}) => ModuleHubAddress(
  serial: serial,
  hub: existing,
  online: online,
  wantedState: status,
  wantedDetail: reason,
  wantedAddress: target,
  reportedAt: '2026-12-08T00:00:00Z',
);

class FakeHubController extends DashboardController {
  final entries = <String, ModuleHubAddress>{
    a: address(a),
    b: address(b, online: false),
  };
  final posts = <Map<String, Object?>>[];
  int reads = 0;

  @override
  List<HubModule> get modules => const [
    HubModule(serial: a, label: '302-1', online: true),
    HubModule(serial: b, label: '302-2', online: false),
  ];

  @override
  Future<List<ModuleHubAddress>> allModuleHubAddresses() async {
    reads++;
    return entries.values.toList();
  }

  @override
  Future<List<ModuleHubAddress>> setModuleHubAddress(
    List<String> serials,
    String? host, {
    int port = 55011,
    bool force = false,
  }) async {
    posts.add({
      'serials': serials.toList(),
      'address': host,
      if (host != null) 'port': port,
      if (force) 'force': true,
    });
    if (host == refused && !force) {
      throw StateError(
        '그 주소에서 허브가 응답하지 않습니다. 새 허브를 먼저 켜고 방화벽(TCP 55011)을 연 뒤 다시 시도해 주세요.',
      );
    }
    return [
      for (final serial in serials)
        entries[serial] = address(
          serial,
          online: entries[serial]!.online,
          status: host == null
              ? null
              : entries[serial]!.online
              ? 'applying'
              : 'pending',
          target: host == null ? null : '$host:$port',
        ),
    ];
  }
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> mount(WidgetTester tester, FakeHubController controller) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1920, 1040);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: ModuleHubAddressDialog(controller: controller)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String k) async {
  await tester.tap(key(k));
  await tester.pumpAndSettle();
}

Future<void> edit(WidgetTester tester, String k, String text) async {
  await tester.enterText(key(k), text);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'valid multi-module change requires confirmation and keeps the target order and port',
    (tester) async {
      final fake = FakeHubController();
      await mount(tester, fake);
      expect(find.text('302-1'), findsOneWidget);
      expect(find.text('오프라인'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(key('hub-port')).controller!.text,
        '55011',
      );
      expect(tester.widget<FilledButton>(key('hub-send')).onPressed, isNull);
      await tap(tester, 'hub-select-all');
      await edit(tester, 'hub-address', '192.0.2.45');
      await edit(tester, 'hub-port', '56011');
      await tap(tester, 'hub-send');
      expect(find.textContaining('측정이 1~2분'), findsOneWidget);
      expect(find.textContaining('120초'), findsWidgets);
      expect(find.textContaining('새 허브를 먼저 켜고'), findsWidgets);
      expect(find.textContaining('192.0.2.45:56011'), findsOneWidget);
      expect(fake.posts, isEmpty);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(fake.posts, isEmpty);
      await tap(tester, 'hub-send');
      await tap(tester, 'hub-send-confirm');
      expect(fake.posts.single, {
        'serials': [a, b],
        'address': '192.0.2.45',
        'port': 56011,
      });
      expect(find.text('적용 중'), findsOneWidget);
      expect(find.text('대기'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'noncanonical IP, URL, and out-of-range port never open confirmation',
    (tester) async {
      final fake = FakeHubController();
      await mount(tester, fake);
      await tap(tester, 'hub-select-$a');
      for (final invalid in [
        '256.1.2.3',
        '192.168.01.8',
        'http://192.0.2.1',
        '192.0.2',
      ]) {
        await edit(tester, 'hub-address', invalid);
        await tap(tester, 'hub-send');
        expect(find.textContaining('같은 IPv4 주소를 입력'), findsOneWidget);
        expect(key('hub-send-confirm'), findsNothing);
      }
      await edit(tester, 'hub-address', '192.0.2.88');
      await edit(tester, 'hub-port', '65536');
      await tap(tester, 'hub-send');
      expect(find.text('1~65535 사이 포트를 입력해 주세요.'), findsOneWidget);
      expect(fake.posts, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unreachable hub exposes opt-in force and demands a separate warning',
    (tester) async {
      final fake = FakeHubController();
      await mount(tester, fake);
      await tap(tester, 'hub-select-$a');
      await edit(tester, 'hub-address', refused);
      expect(key('hub-force'), findsNothing);
      await tap(tester, 'hub-send');
      await tap(tester, 'hub-send-confirm');
      expect(find.textContaining('그 주소에서 허브가 응답하지 않습니다'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(key('hub-force')).value, isFalse);
      expect(fake.posts, [
        {
          'serials': [a],
          'address': refused,
          'port': 55011,
        },
      ]);
      await tap(tester, 'hub-force');
      await edit(tester, 'hub-port', '55012');
      expect(key('hub-force'), findsNothing);
      await edit(tester, 'hub-port', '55011');
      await tap(tester, 'hub-send');
      await tap(tester, 'hub-send-confirm');
      await tap(tester, 'hub-force');
      await tap(tester, 'hub-send');
      expect(find.text('응답하지 않는 주소로 강제 변경할까요?'), findsOneWidget);
      expect(fake.posts, hasLength(2));
      await tap(tester, 'hub-force-confirm');
      expect(fake.posts.last, {
        'serials': [a],
        'address': refused,
        'port': 55011,
        'force': true,
      });
      expect(key('hub-force'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'polls applying, moved, reverted, and unsupported firmware without losing moved rows',
    (tester) async {
      final fake = FakeHubController();
      fake.entries[a] = address(
        a,
        status: 'applying',
        target: '192.0.2.91:55011',
      );
      fake.entries[b] = address(
        b,
        status: 'applying',
        target: '192.0.2.91:55011',
      );
      fake.entries['HRS-2026-0003'] = address(
        'HRS-2026-0003',
        status: 'failed',
        reason: 'firmware has no hub address support',
      );
      fake.entries['HRS-2026-0004'] = address(
        'HRS-2026-0004',
        status: 'applied',
      );
      await mount(tester, fake);
      expect(find.text('적용 중'), findsNWidgets(2));
      expect(find.text('적용됨'), findsOneWidget);
      expect(find.textContaining('펌웨어를 업데이트해 주세요'), findsOneWidget);
      final before = fake.reads;
      fake.entries[a] = address(
        a,
        status: 'moved',
        online: false,
        target: '192.0.2.91:55011',
      );
      fake.entries[b] = address(
        b,
        status: 'failed',
        reason: 'reverted',
        target: '192.0.2.91:55011',
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(fake.reads, greaterThan(before));
      expect(find.text('이동함'), findsOneWidget);
      expect(find.textContaining('원래 허브로 돌아왔습니다'), findsOneWidget);
      expect(find.textContaining('새 허브 대시보드에서 확인하세요'), findsOneWidget);
      expect(tester.widget<Checkbox>(key('hub-select-$a')).onChanged, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'only a pending stored change can be cancelled after confirmation',
    (tester) async {
      final fake = FakeHubController();
      fake.entries[a] = address(
        a,
        status: 'pending',
        target: '192.0.2.91:55011',
      );
      fake.entries[b] = address(
        b,
        status: 'applying',
        target: '192.0.2.91:55011',
      );
      await mount(tester, fake);
      expect(key('hub-cancel-$a'), findsOneWidget);
      expect(key('hub-cancel-$b'), findsNothing);
      await tap(tester, 'hub-cancel-$a');
      expect(fake.posts, isEmpty);
      expect(find.textContaining('현재 사용하는 허브 주소는 바뀌지 않습니다'), findsOneWidget);
      await tap(tester, 'hub-cancel-confirm');
      expect(fake.posts.single, {
        'serials': [a],
        'address': null,
      });
      expect(key('hub-cancel-$a'), findsNothing);
      expect(find.text('변경 없음'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    '1920x1040 keeps the editor and footer in view; only the table scrolls',
    (tester) async {
      final fake = FakeHubController();
      for (var i = 3; i <= 22; i++) {
        final serial = 'HRS-2026-${i.toString().padLeft(4, '0')}';
        fake.entries[serial] = address(serial);
      }
      await mount(tester, fake);
      expect(key('hub-compact-body'), findsNothing);
      expect(key('hub-address').hitTestable(), findsOneWidget);
      expect(key('hub-port').hitTestable(), findsOneWidget);
      expect(key('hub-send').hitTestable(), findsOneWidget);
      final table = tester.state<ScrollableState>(
        find.descendant(
          of: key('hub-address-table'),
          matching: find.byType(Scrollable),
        ),
      );
      expect(table.position.maxScrollExtent, greaterThan(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
