import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/models/vital_row.dart';
import 'package:rhc_monitor/services/app_update.dart';
import 'package:rhc_monitor/services/assignment_store.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/services/patient_repository.dart';
import 'package:rhc_monitor/services/vital_data_service.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';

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
    final store = _Store()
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
  int downloads = 0;
  bool fail = false;

  @override
  Future<List<HubModule>> modules() async => const [];

  @override
  Future<DashboardRelease?> dashboardRelease() async => _release;

  @override
  Future<void> downloadDashboard(
    DashboardRelease release,
    File target, {
    void Function(int received)? progress,
  }) async {
    downloads++;
    if (fail) throw StateError('hub went down');
    progress?.call(3);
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
