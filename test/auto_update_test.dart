import 'dart:async';
import 'dart:io';

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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
import 'package:rhc_monitor/widgets/dashboard_page.dart';

const _release = DashboardRelease(
  version: 'new2',
  sha256: 'ab',
  size: 3,
  signature: 'c2ln',
);

void main() {
  late DateTime now;
  late _Vitals vitals;
  late _Updater updater;
  late _Hub hub;
  late _Store store;
  late int exits;
  late DashboardController controller;

  Future<void> build(
    WidgetTester tester, {
    bool autoUpdate = true,
    bool alert = false,
  }) async {
    now = DateTime(2026, 12, 10, 9);
    vitals = _Vitals()..heart = alert ? 40 : 72;
    updater = _Updater();
    hub = _Hub();
    exits = 0;
    store = _Store()
      ..settings = MonitorSettings(
        hubUrl: 'http://127.0.0.1:1',
        autoUpdate: autoUpdate,
      );
    controller = DashboardController(
      patientRepository: _Patients(),
      vitalDataService: vitals,
      hubClientFactory: (_) => hub,
      assignmentStore: store,
      clock: () => now,
      updater: updater,
      exitApp: () => exits++,
    );
    await controller.init();
  }

  /// Let [seconds] pass in live ticks of 2 s.
  Future<void> wait(WidgetTester tester, int seconds) async {
    for (var t = 0; t < seconds; t += 2) {
      now = now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
    }
  }

  Future<void> done(WidgetTester tester) async {
    controller.dispose();
    await tester.pump(const Duration(seconds: 3));
  }

  Future<void> showDashboard(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(body: DashboardPage()),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> closeDashboard(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await done(tester);
  }

  final countdown = find.byKey(const ValueKey('dashboard-update-countdown'));

  testWidgets(
    'a slow hub does not make a settings save wait for piled-up ticks',
    (tester) async {
      await build(tester, autoUpdate: false);
      vitals.refreshTime = const Duration(seconds: 9);
      await wait(tester, 30);
      // One tick at a time: about 30 s / 9 s, not one per 2 s.
      expect(vitals.refreshes, lessThanOrEqualTo(5));
      var saved = false;
      unawaited(
        controller
            .saveSettings(
              MonitorSettings(
                hubUrl: controller.settings.hubUrl,
                hospitalName: '새 병원',
                autoUpdate: false,
              ),
            )
            .then((_) => saved = true),
      );
      // At most the tick in progress runs before the save.
      await tester.pump(const Duration(seconds: 10));
      expect(saved, isTrue);
      expect(store.settings!.hospitalName, '새 병원');
      await done(tester);
      await tester.pump(const Duration(seconds: 20));
    },
  );
  final downloading = find.byKey(const ValueKey('dashboard-update-download'));
  final manualUpdate = find.byKey(const ValueKey('dashboard-app-update'));
  final updateDialog = find.byKey(const ValueKey('dashboard-update-dialog'));

  testWidgets('countdown refreshes and its later action postpones the update', (
    tester,
  ) async {
    await build(tester);
    hub.release = const DashboardRelease(
      version: 'new2',
      sha256: 'ab',
      size: 20 << 20,
      signature: 'c2ln',
      note: '대시보드 안정성 개선',
    );
    await showDashboard(tester);
    expect(countdown, findsNothing);
    await wait(tester, 2);
    await tester.pump();
    expect(countdown, findsOneWidget);
    expect(find.text('새 버전 new2 · 60초 뒤 설치합니다.'), findsOneWidget);
    expect(find.text('설치하는 동안 대시보드가 10~20초 꺼졌다가 다시 켜집니다.'), findsOneWidget);
    final note = find.text('업데이트 노트 · 대시보드 안정성 개선');
    expect(tester.widget<Text>(note).maxLines, 1);
    expect(
      tester.getTopLeft(countdown).dy,
      greaterThan(tester.getBottomLeft(manualUpdate).dy),
    );
    await wait(tester, 2);
    await tester.pump();
    expect(find.text('새 버전 new2 · 58초 뒤 설치합니다.'), findsOneWidget);

    await tester.tap(find.text('지금 설치'));
    await tester.pumpAndSettle();
    expect(updateDialog, findsOneWidget);
    await tester.tap(
      find.descendant(of: updateDialog, matching: find.text('나중에')),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(of: countdown, matching: find.text('나중에')),
    );
    await tester.pumpAndSettle();
    expect(controller.autoUpdateSecondsLeft, isNull);
    expect(countdown, findsNothing);
    await wait(tester, 64);
    expect(hub.downloads, 0);
    expect(manualUpdate, findsOneWidget);
    expect(tester.takeException(), isNull);
    await closeDashboard(tester);
  });

  testWidgets('install replaces the countdown with download progress', (
    tester,
  ) async {
    await build(tester);
    hub
      ..release = const DashboardRelease(
        version: 'new2',
        sha256: 'ab',
        size: 20 << 20,
        signature: 'c2ln',
      )
      ..chunkSize = 5 << 20
      ..downloadHold = Completer<void>();
    await showDashboard(tester);
    await wait(tester, 2);
    await tester.pump();
    final bannerTop = tester.getTopLeft(countdown).dy;

    await tester.tap(manualUpdate);
    await tester.pumpAndSettle();
    await wait(tester, 60);
    await tester.pump();
    final installButton = find.byKey(
      const ValueKey('dashboard-update-install'),
    );
    expect(tester.widget<FilledButton>(installButton).onPressed, isNull);
    await tester.tap(
      find.descendant(of: updateDialog, matching: find.text('닫기')),
    );
    await tester.pumpAndSettle();

    expect(countdown, findsNothing);
    expect(tester.getTopLeft(downloading).dy, bannerTop);
    expect(find.text('새 버전을 받는 중… 5.0 / 20.0 MB'), findsOneWidget);
    final progress = find.descendant(
      of: downloading,
      matching: find.byType(LinearProgressIndicator),
    );
    expect(tester.widget<LinearProgressIndicator>(progress).value, 0.25);
    expect(find.text('지금 설치'), findsNothing);
    expect(find.text('나중에'), findsNothing);
    expect(hub.downloads, 1);
    hub.downloadHold!.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await closeDashboard(tester);
  });

  testWidgets('alert hold and failure appear beside the manual update action', (
    tester,
  ) async {
    await build(tester, alert: true);
    await showDashboard(tester);
    await wait(tester, 2);
    await tester.pump();
    expect(find.text('알림 처리 후 자동 설치'), findsOneWidget);
    expect(countdown, findsNothing);
    await tester.tap(manualUpdate);
    await tester.pumpAndSettle();
    expect(updateDialog, findsOneWidget);
    await tester.tap(
      find.descendant(of: updateDialog, matching: find.text('나중에')),
    );
    await tester.pumpAndSettle();

    vitals.heart = 72;
    await wait(tester, 2);
    await tester.pump();
    expect(countdown, findsOneWidget);
    vitals.heart = 40;
    await wait(tester, 2);
    await tester.pump();
    expect(countdown, findsNothing);
    expect(find.text('알림 처리 후 자동 설치'), findsOneWidget);

    vitals.heart = 72;
    hub.fail = true;
    await wait(tester, 62);
    await tester.pump();
    expect(
      find.byTooltip('자동 설치 실패: hub went down\n30분 뒤 다시 시도'),
      findsOneWidget,
    );
    expect(downloading, findsNothing);
    expect(tester.widget<FilledButton>(manualUpdate).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
    await closeDashboard(tester);
  });

  testWidgets('global settings saves and restores the auto-install switch', (
    tester,
  ) async {
    await build(tester);
    await showDashboard(tester);
    final autoSwitch = find.byKey(const ValueKey('auto-update-switch'));

    Future<void> openSettings() async {
      await tester.tap(find.text('전체 설정'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-menu-update')));
      await tester.pumpAndSettle();
      expect(autoSwitch.hitTestable(), findsOneWidget);
    }

    await openSettings();
    expect(tester.widget<SwitchListTile>(autoSwitch).value, isTrue);
    await tester.tap(autoSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(autoSwitch).value, isFalse);
    await tester.tap(find.text('설정 저장'));
    await tester.pumpAndSettle();
    expect(controller.settings.autoUpdate, isFalse);
    expect(store.settings?.autoUpdate, isFalse);

    await openSettings();
    expect(tester.widget<SwitchListTile>(autoSwitch).value, isFalse);

    // An https hub asks for the access code and names the file with its
    // backslashes (a Dart '\a' once swallowed them).
    await tester.tap(find.byKey(const ValueKey('settings-menu-hub')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'http://127.0.0.1:1'),
      'https://192.168.0.10:8770',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hub-access-code')), findsOneWidget);
    expect(
      find.textContaining(r'data\api-tls\dashboard-access-code.txt'),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
    await closeDashboard(tester);
  });

  testWidgets('program settings shows both versions and opens the updater', (
    tester,
  ) async {
    await build(tester, autoUpdate: false);
    await showDashboard(tester);
    await wait(tester, 2);
    await tester.tap(find.text('전체 설정'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-menu-update')));
    await tester.pumpAndSettle();
    expect(find.text('현재 대시보드 버전'), findsOneWidget);
    expect(find.text(controller.dashboardVersion!), findsOneWidget);
    expect(find.text('허브의 새 버전'), findsOneWidget);
    expect(find.text(_release.version), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-app-update')));
    await tester.pumpAndSettle();
    expect(updateDialog.hitTestable(), findsOneWidget);
    expect(find.textContaining('새 버전  new2'), findsOneWidget);
    expect(hub.downloads, 0);
    expect(tester.takeException(), isNull);
    await closeDashboard(tester);
  });

  testWidgets('installs by itself 60 s after a quiet hub offers a build', (
    tester,
  ) async {
    await build(tester);
    await wait(tester, 2);
    expect(controller.dashboardUpdate?.version, 'new2');
    expect(controller.autoUpdateSecondsLeft, inInclusiveRange(55, 60));
    await wait(tester, 40);
    expect(updater.launched, 0);
    await wait(tester, 22);
    expect(updater.launched, 1);
    expect(hub.downloads, 1);
    expect(exits, 1);
    await done(tester);
  });

  testWidgets(
    'Full screen keeps settings, update notice and restart preference',
    (tester) async {
      await build(tester);
      await showDashboard(tester);
      await tester.tap(find.text('전체 화면'));
      await tester.pumpAndSettle();
      expect(find.text('전체 화면 종료'), findsOneWidget);

      await tester.tap(find.text('전체 설정'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('전체 설정 닫기'), findsOneWidget);
      await tester.tap(find.byTooltip('전체 설정 닫기'));
      await tester.pumpAndSettle();
      expect(find.text('전체 화면 종료'), findsOneWidget);

      await wait(tester, 2);
      expect(countdown, findsOneWidget);
      expect(controller.autoUpdateSecondsLeft, inInclusiveRange(55, 60));
      expect(find.textContaining('새 버전 new2 ·'), findsOneWidget);
      await tester.tap(find.text('지금 설치'));
      await tester.pumpAndSettle();
      expect(updateDialog.hitTestable(), findsOneWidget);
      await tester.tap(
        find.descendant(of: updateDialog, matching: find.text('나중에')),
      );
      await tester.pumpAndSettle();
      await wait(tester, 60);
      expect(updater.launched, 1);
      expect(exits, 1);
      expect(store.settings!.fullscreen, isTrue);
      expect(tester.takeException(), isNull);
      await closeDashboard(tester);
    },
  );

  testWidgets('waits while an alert is open, and an alert stops the count', (
    tester,
  ) async {
    await build(tester, alert: true);
    await wait(tester, 4);
    expect(controller.autoUpdateWaitsForAlerts, isTrue);
    expect(controller.autoUpdateSecondsLeft, isNull);
    await wait(tester, 120);
    expect(updater.launched, 0);

    vitals.heart = 72; // the alert clears by itself
    await wait(tester, 2);
    expect(controller.autoUpdateWaitsForAlerts, isFalse);
    expect(controller.autoUpdateSecondsLeft, isNotNull);
    await wait(tester, 30);
    vitals.heart = 40; // a new alert during the countdown
    await wait(tester, 2);
    expect(controller.autoUpdateSecondsLeft, isNull);
    await wait(tester, 60);
    expect(updater.launched, 0);
    await done(tester);
  });

  testWidgets('[나중에] postpones it for an hour; the setting turns it off', (
    tester,
  ) async {
    await build(tester);
    await wait(tester, 10);
    controller.postponeAutoUpdate();
    expect(controller.autoUpdateSecondsLeft, isNull);
    await wait(tester, 58 * 60);
    expect(updater.launched, 0);
    await wait(tester, 2 * 60 + 62);
    expect(updater.launched, 1);
    await done(tester);

    await build(tester, autoUpdate: false);
    await wait(tester, 120);
    expect(controller.dashboardUpdate?.version, 'new2');
    expect(controller.autoUpdateSecondsLeft, isNull);
    expect(updater.launched, 0);
    await done(tester);
  });

  testWidgets('a failed download keeps this program and retries later', (
    tester,
  ) async {
    await build(tester);
    hub.fail = true;
    await wait(tester, 62);
    expect(exits, 0);
    expect(controller.autoUpdateError, contains('down'));
    expect(controller.installingUpdate, isFalse);
    await wait(tester, 10 * 60);
    expect(hub.downloads, 1); // not again within 30 minutes
    await done(tester);
  });

  test('the setting survives saving and is on by default', () {
    expect(MonitorSettings().autoUpdate, isTrue);
    final off = MonitorSettings(autoUpdate: false);
    expect(MonitorSettings.fromJson(off.toJson()).autoUpdate, isFalse);
    expect(off.copyWith(layoutPresets: const []).autoUpdate, isFalse);
    expect(
      MonitorSettings.fromJson(MonitorSettings().toJson()).autoUpdate,
      isTrue,
    );
  });
}

class _Patients extends PatientRepository {
  @override
  Future<Map<String, List<Bed>>> loadRooms() async => {
    '201': [
      Bed(
        room: '201',
        bedNo: 1,
        name: '예시 환자 가',
        patientId: 'A-1',
        age: '80',
        gender: '여',
        bloodType: 'A',
        disease: '',
        notes: '',
      ),
    ],
  };
}

class _Vitals extends VitalDataService {
  double heart = 72;
  Duration refreshTime = Duration.zero;
  int refreshes = 0;

  @override
  Future<void> refresh() async {
    refreshes++;
    if (refreshTime > Duration.zero) await Future<void>.delayed(refreshTime);
  }

  @override
  bool get isLive => true;

  @override
  Future<void> preload(
    Iterable<String> rooms,
    Map<String, List<int>> bedNumbers,
  ) async {}

  @override
  int get maxRowCount => 0;

  @override
  List<VitalRow> rowsOf(String label) => [current(label, 0)!];

  @override
  VitalRow? current(String label, int cursor) =>
      VitalRow(heart: heart, resp: 18, fall: 0);
}

class _Hub extends HubClient {
  _Hub() : super('http://127.0.0.1:1');

  @override
  Future<FirmwareRollout?> rolloutStatus() async => null;

  int downloads = 0;
  bool fail = false;
  DashboardRelease release = _release;
  int chunkSize = 3;
  Completer<void>? downloadHold;

  @override
  Future<List<HubModule>> modules() async => const [];

  @override
  Future<DashboardRelease?> dashboardRelease() async => release;

  @override
  Future<void> downloadDashboard(
    DashboardRelease release,
    File target, {
    void Function(int received)? progress,
  }) async {
    downloads++;
    if (fail) throw StateError('hub went down');
    progress?.call(chunkSize);
    await downloadHold?.future;
  }
}

class _Updater extends AppUpdater {
  int launched = 0;

  @override
  String? get localVersion => 'old1';

  @override
  bool offers(DashboardRelease? release) =>
      release != null && release.version != localVersion;

  @override
  Future<void> launchInstaller(
    File zip,
    DashboardRelease release, {
    String keyXml = AppUpdater.signingKeyXml,
    int? waitPid,
  }) async => launched++;
}

class _Store extends AssignmentStore {
  MonitorSettings? settings;
  final entries = <Map<String, dynamic>>[];

  @override
  Future<MonitorSettings?> loadSettings() async => settings;
  @override
  Future<void> saveSettings(MonitorSettings value) async => settings = value;
  @override
  Future<Map<String, Bed>> load() async => {};
  @override
  Future<void> save(Iterable<Bed> beds) async {}
  @override
  Future<List<Map<String, dynamic>>> loadAlertEntries() async => entries;
  @override
  Future<void> appendAlertEntries(List<Map<String, dynamic>> values) async =>
      entries.addAll(values);
}
