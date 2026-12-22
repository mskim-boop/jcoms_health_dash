import 'dart:convert';
import 'dart:io';
import '../widgets/dashboard_bed.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../logic/alert_statistics.dart';
import '../logic/measurement_statistics.dart';
import '../logic/record_range.dart';
import '../models/bed.dart';
import '../models/heart_correction.dart';
import '../models/monitor_settings.dart';
import '../models/vital_row.dart';
import '../services/app_update.dart';
import '../services/assignment_store.dart';
import '../services/patient_repository.dart';
import '../services/hub_client.dart';
import '../services/live_vital_service.dart';
import '../services/vital_data_service.dart';
import '../services/vital_source.dart';
import '../services/window_fullscreen.dart';

const kRotationTick = Duration(seconds: 10);
const kResumeDelay = Duration(seconds: 20);

/// How often live values are fetched from the MedicalRadar hub.
const kLiveTick = Duration(seconds: 2);

class DashboardController extends ChangeNotifier {
  DashboardController({
    PatientRepository? patientRepository,
    VitalSource? vitalDataService,
    HubClient Function(String url)? hubClientFactory,
    AssignmentStore? assignmentStore,
    DateTime Function()? clock,
    AppUpdater? updater,
    void Function()? exitApp,
    Future<void> Function(bool)? applyFullscreen,
  }) : _clock = clock ?? DateTime.now,
       _updater = updater ?? AppUpdater(),
       _exitApp = exitApp ?? (() => exit(0)),
       _applyFullscreen = applyFullscreen ?? setWindowFullscreen,
       _patientRepository = patientRepository ?? PatientRepository(),
       _sourceInjected = vitalDataService != null,
       // Keep the public constructor parameter name.
       // ignore: prefer_initializing_formals
       _hubClientFactory = hubClientFactory,
       _vitals = vitalDataService ?? VitalDataService(),
       _assignmentStore = assignmentStore ?? AssignmentStore();

  final DateTime Function() _clock;
  final PatientRepository _patientRepository;
  final bool _sourceInjected;
  final HubClient Function(String url)? _hubClientFactory;
  HubClient? _hub;
  String? _hubKey;
  List<HubModule> _modules = const [];
  int _moduleTick = 0;
  // A live tick is queued or running. Ticks must not pile up in the save
  // queue behind a slow hub, or a settings save waits for all of them.
  bool _ticking = false;
  final AppUpdater _updater;
  final void Function() _exitApp;
  final Future<void> Function(bool) _applyFullscreen;
  DashboardRelease? _dashboardUpdate;
  int _updateTick = 0;
  late final String? _dashboardVersion = _updater.localVersion;

  /// Build name of this dashboard (version.txt), null for a development run.
  String? get dashboardVersion => _dashboardVersion;

  /// A newer dashboard build the hub offers, or null. Checked at start and
  /// every 10 minutes while the hub is connected.
  DashboardRelease? get dashboardUpdate => _dashboardUpdate;

  /// When the automatic install starts (60 s countdown), or null.
  DateTime? get autoUpdateAt => _autoUpdateAt;
  DateTime? _autoUpdateAt;
  DateTime? _autoUpdatePostponed;

  /// Seconds left before the automatic install, or null.
  int? get autoUpdateSecondsLeft {
    final at = _autoUpdateAt;
    if (at == null) return null;
    final left = at.difference(_clock()).inMilliseconds;
    return left <= 0 ? 0 : (left / 1000).ceil();
  }

  /// A build waits for automatic install until no alert is open.
  bool get autoUpdateWaitsForAlerts =>
      _dashboardUpdate != null &&
      settings.autoUpdate &&
      _autoUpdateAt == null &&
      !_installingUpdate &&
      _hasOpenAlert;

  /// True from the start of an install (download) until this program exits.
  bool get installingUpdate => _installingUpdate;
  bool _installingUpdate = false;

  /// Bytes of the automatic install's download so far.
  int get updateReceived => _updateReceived;
  int _updateReceived = 0;

  /// Why the last automatic install did not happen; it retries in 30 min.
  String? autoUpdateError;

  static const autoUpdateCountdown = Duration(seconds: 60);
  static const autoUpdatePostpone = Duration(hours: 1);

  bool get _hasOpenAlert => allBeds
      .where((b) => !b.isVacant)
      .any((b) => visibleAlert(DashboardBed(b, vitalFor(b), settings)));

  /// Staff pressed [나중에]: ask again in an hour.
  void postponeAutoUpdate() {
    _autoUpdateAt = null;
    _autoUpdatePostponed = _clock().add(autoUpdatePostpone);
    notifyListeners();
  }

  /// Called every live tick: start, hold or finish the countdown.
  void _stepAutoUpdate() {
    final now = _clock();
    final postponed = _autoUpdatePostponed;
    if (_dashboardUpdate == null ||
        !settings.autoUpdate ||
        _installingUpdate ||
        (postponed != null && now.isBefore(postponed)) ||
        _hasOpenAlert) {
      _autoUpdateAt = null; // an alert cancels a running countdown
      return;
    }
    final at = _autoUpdateAt;
    if (at == null) {
      _autoUpdateAt = now.add(autoUpdateCountdown);
    } else if (!now.isBefore(at)) {
      _autoUpdateAt = null;
      unawaited(_autoInstall());
    }
  }

  Future<void> _autoInstall() async {
    try {
      autoUpdateError = null;
      await installDashboardUpdate(
        progress: (received) {
          _updateReceived = received;
          if (!_disposed) notifyListeners();
        },
      );
    } catch (error) {
      autoUpdateError = error is StateError ? error.message : '$error';
      _autoUpdatePostponed = _clock().add(const Duration(minutes: 30));
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _checkDashboardUpdate() async {
    final hub = _hubClient;
    if (hub == null) return;
    try {
      final release = await hub.dashboardRelease();
      _dashboardUpdate = _updater.offers(release) ? release : null;
    } catch (_) {
      // An older hub has no /api/dashboard; keep what we knew.
    }
  }

  /// Download [dashboardUpdate] from the hub, start the installer and quit;
  /// the installer starts the new dashboard (or the old one if it fails).
  Future<void> installDashboardUpdate({
    void Function(int received)? progress,
  }) async {
    final release = _dashboardUpdate;
    if (release == null) throw StateError('설치할 업데이트가 없습니다.');
    if (_installingUpdate) throw StateError('이미 업데이트를 설치하고 있습니다.');
    _installingUpdate = true;
    _autoUpdateAt = null;
    _updateReceived = 0;
    if (!_disposed) notifyListeners();
    try {
      final target = _updater.downloadTarget(release);
      await _liveHub.downloadDashboard(release, target, progress: progress);
      await _updater.launchInstaller(target, release);
    } catch (_) {
      _installingUpdate = false;
      if (!_disposed) notifyListeners();
      rethrow;
    }
    // A window preference being saved must reach disk before the restart.
    await _pendingSave;
    _exitApp();
  }

  /// Modules the hub knows (live mode only).
  List<HubModule> get modules => _modules;

  /// Serial of the module assigned to a bed, if any.
  String? moduleSerial(String bedLabel) {
    for (final module in _modules) {
      if (module.label == bedLabel) return module.serial;
    }
    return null;
  }

  /// Installation values of the module on a bed, if any.
  ModuleInstallation? moduleInstallation(String bedLabel) {
    for (final module in _modules) {
      if (module.label == bedLabel) return module.installation;
    }
    return null;
  }

  HubClient? get _hubClient {
    final url = _settings.hubUrl;
    if (url == null) return null;
    final code = _settings.hubAccessCode;
    final key = '$url ${code ?? ''}';
    if (_hub == null || _hubKey != key) {
      _hub?.close();
      _hub = _hubClientFactory?.call(url) ?? HubClient(url, accessCode: code);
      _hubKey = key;
    }
    return _hub;
  }

  Future<void> _refreshModules() async {
    final hub = _hubClient;
    if (hub == null) {
      _modules = const [];
      return;
    }
    try {
      _modules = await hub.modules();
    } catch (_) {
      // Keep the last list; the toolbar already reports a hub outage.
    }
  }

  HubClient get _liveHub {
    final hub = _hubClient;
    if (hub == null) throw StateError('실시간 허브가 설정되지 않았습니다.');
    return hub;
  }

  /// Last hospital-wide firmware update (null when none since the hub
  /// started).
  Future<FirmwareRollout?> firmwareRolloutStatus() => _liveHub.rolloutStatus();

  Future<EngineInfo?> engineStatus() => _liveHub.engineStatus();

  Future<int?> fallLevel() => _liveHub.fallLevel();

  Future<int> setFallLevel(int level) => _liveHub.setFallLevel(level);

  Future<EngineInfo> setEngineAuto(bool auto) => _liveHub.setEngineAuto(auto);

  Future<void> checkEngine() => _liveHub.checkEngine();

  Future<void> applyEngine(String version) => _liveHub.applyEngine(version);

  Future<void> rollbackEngine() => _liveHub.rollbackEngine();

  /// Update every module the hub knows with the firmware file at [path] on
  /// this PC, one after another; the hub stops at the first failure or
  /// roll-back. The file is sent to the hub first, so the dashboard may run on
  /// another PC than the hub.
  Future<FirmwareRollout> startFirmwareRollout(String path) async {
    final hub = _liveHub;
    final List<int> bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException {
      throw StateError('펌웨어 파일을 읽을 수 없습니다. 파일 경로를 확인해 주세요.');
    }
    final name = path.split(RegExp(r'[\\/]')).last;
    return hub.startRollout(await hub.uploadFirmware(bytes, name));
  }

  /// Wi-Fi list and signal of one module (hub database + module report).
  Future<ModuleWifi> moduleWifi(String serial) => _liveHub.wifi(serial);

  /// Networks the module sees at its bed, strongest first.
  Future<List<ScannedWifi>> scanModuleWifi(String serial) =>
      _liveHub.scanWifi(serial);

  /// Hub address of one module (the change stored here and what it reports).
  Future<ModuleHubAddress> moduleHubAddress(String serial) =>
      _liveHub.hubAddress(serial);

  /// Hub address of every module.
  Future<List<ModuleHubAddress>> allModuleHubAddresses() =>
      _liveHub.hubAddressAll();

  /// Move [serials] to the hub at [address]:[port] (each module tries it for
  /// 2 minutes and comes back if nothing there takes it). Null [address]
  /// forgets a stored change.
  Future<List<ModuleHubAddress>> setModuleHubAddress(
    List<String> serials,
    String? address, {
    int port = 55011,
    bool force = false,
  }) => _liveHub.setHubAddress(serials, address, port: port, force: force);

  /// Wi-Fi of every module the hub knows.
  Future<List<ModuleWifi>> allModuleWifi() => _liveHub.wifiAll();

  /// Store a Wi-Fi list for [serials]; each module gets it now (it restarts
  /// on trial and goes back to its previous list if it cannot reach the hub)
  /// or when it next connects.
  Future<List<ModuleWifi>> setModuleWifi(
    List<String> serials,
    List<WifiNetworkInput> networks,
  ) => _liveHub.setWifi(serials, networks);

  /// Last empty-room learning run of a module and its current geometry.
  Future<({LearnStatus? job, Map<String, double>? geometry})> learnStatus(
    String serial,
  ) => _liveHub.learnStatus(serial);

  /// Start empty-room learning; the hub keeps the new profile as a new
  /// installation record of the same bed when it succeeds.
  Future<LearnStatus> startLearn(String serial, Map<String, double> geometry) =>
      _liveHub.startLearn(serial, geometry);

  /// Reload the module list (after learning changed an installation).
  Future<void> refreshModules() async {
    await _refreshModules();
    if (!_disposed) notifyListeners();
  }

  /// Install [serial] on [bed] with [installation] values (empty serial:
  /// uninstall the bed's module). Nothing is sent when the module and the
  /// values are unchanged; changed values start a new installation record.
  Future<void> assignModule(
    Bed bed,
    String serial, [
    ModuleInstallation? installation,
  ]) => _queueSave(() async {
    final hub = _hubClient;
    if (hub == null) throw StateError('실시간 허브가 설정되지 않았습니다.');
    final current = moduleSerial(bed.label);
    final now = moduleInstallation(bed.label);
    if (serial == (current ?? '') &&
        (serial.isEmpty ||
            installation == null ||
            installation.sameValues(now))) {
      return;
    }
    if (serial.isEmpty) {
      await hub.unassign(current!);
    } else {
      if (!HubClient.serialPattern.hasMatch(serial)) {
        throw StateError('모듈 시리얼은 JCC-2026-0001 형식입니다.');
      }
      await hub.install(
        serial,
        bed.room,
        bed.bedNo,
        installation ??
            (serial == current ? now : null) ??
            const ModuleInstallation(),
      );
    }
    await _refreshModules();
    await _vitals.refresh();
    if (!_disposed) notifyListeners();
  });
  VitalSource _vitals;

  /// True while values come from the hub instead of recorded CSV.
  bool get isLive => _vitals.isLive;

  /// Hub connection problem to show on screen, or null.
  String? get liveError => _vitals.error;

  VitalSource _sourceFor(MonitorSettings settings) => settings.hubUrl == null
      ? VitalDataService()
      : LiveVitalService(settings.hubUrl!, accessCode: settings.hubAccessCode);
  final AssignmentStore _assignmentStore;
  final _sourceBeds = <String, Bed>{};
  RoomLayout _sourceRooms = {};
  RoomLayout _rooms = {};
  MonitorSettings _settings = MonitorSettings();
  MonitorSettings get settings => _settings;
  List<int> get floors => ({
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    ..._settings.floorOverrides.keys,
    for (final room in _rooms.keys) int.parse(room[0]),
  }.toList()..sort());

  RoomLayout roomsForFloor(int floor) => {
    for (final room in _rooms.entries)
      if (int.parse(room.key[0]) == floor) room.key: List.of(room.value),
  };

  final alertJournal = <Map<String, dynamic>>[];
  final _lastSignal = <String, String>{};
  final _actions = <String, String>{};
  final _due = <String, DateTime>{};
  String? journalError;
  String alertKey(Bed b) => jsonEncode([
    b.label,
    b.patientId,
    b.name,
    b.measurementsSince?.toIso8601String(),
  ]);
  String signal(DashboardBed r) => r.needsAttention
      ? [r.heart.name, r.breath.name, r.fall.name].join('/')
      : '';
  String? disposition(Bed b) => _actions[alertKey(b)];
  bool visibleAlert(DashboardBed r) {
    final action = disposition(r.bed);
    return !r.bed.isVacant &&
        (action == '재확인' ||
            (r.needsAttention && action != '조치완료' && action != '30분 후 다시 확인'));
  }

  void _applyEntry(Map<String, dynamic> e) {
    final key = e['key'] as String;
    final action = e['action'] as String;
    if (e.containsKey('signal')) {
      _lastSignal[key] = e['signal'] as String;
      if (!_due.containsKey(key) &&
          _actions[key] != '재확인' &&
          (_actions[key] != '지속관찰' || e['signal'] == '')) {
        _actions.remove(key);
      }
    } else {
      _actions[key] = action;
      if (action == '30분 후 다시 확인') {
        _due[key] = DateTime.parse(e['until'] as String);
      } else {
        _due.remove(key);
      }
    }
    alertJournal.add(e);
  }

  Map<String, dynamic> _entry(DashboardBed r, String action, DateTime now) => {
    'key': alertKey(r.bed),
    'bed': r.bed.label,
    'patient': r.bed.name,
    'action': action,
    'time': now.toUtc().toIso8601String(),
    'reason': r.reasons.join(' · '),
    if (r.heart.alertText.isNotEmpty) ...{
      'heartRaw': r.row!.heart,
      'heartMedian': r.row!.heartMedian,
    },
    'recordedAt': r.row?.recordedAt?.toIso8601String(),
  };

  Future<void> _record(List<Map<String, dynamic>> entries) async {
    if (entries.isEmpty) return;
    await _assignmentStore.appendAlertEntries(entries);
    for (final entry in entries) {
      _applyEntry(entry);
    }
  }

  Future<void> handleAlert(DashboardBed r, String action) =>
      _queueSave(() async {
        final b = _beds[r.bed.label];
        if (b == null || alertKey(b) != alertKey(r.bed)) {
          throw StateError('환자 배정이 변경되었습니다.');
        }
        final current = DashboardBed(b, vitalFor(b), settings);
        if (!visibleAlert(current) || signal(current) != signal(r)) {
          throw StateError('알림 상태가 변경되었습니다. 다시 확인해 주세요.');
        }
        final now = _clock();
        await _record([
          {
            ..._entry(current, action, now),
            if (action == '30분 후 다시 확인')
              'until': now
                  .add(const Duration(minutes: 30))
                  .toUtc()
                  .toIso8601String(),
          },
        ]);
        if (!_disposed) notifyListeners();
      });

  Future<void> _scanAlerts() async {
    final now = _clock();
    final entries = <Map<String, dynamic>>[];
    for (final b in allBeds.where((b) => !b.isVacant)) {
      final r = DashboardBed(b, vitalFor(b), settings);
      final key = alertKey(b);
      final sig = signal(r);
      final due = _due[key];
      if (sig != (_lastSignal[key] ?? '')) {
        entries.add({
          ..._entry(
            r,
            sig.isEmpty
                ? '상태 해제'
                : due != null && now.isBefore(due)
                ? '보류 중 알림'
                : r.status.label,
            now,
          ),
          'signal': sig,
        });
      }
      if (due != null && !now.isBefore(due)) entries.add(_entry(r, '재확인', now));
    }
    try {
      await _record(entries);
      journalError = null;
    } catch (_) {
      journalError = '알림 로그를 저장하지 못했습니다.';
    }
  }

  bool loading = true;
  String? loadError;
  String? assignmentLoadError;
  final _beds = <String, Bed>{};
  final _assignmentRows = <String, List<VitalRow>>{};
  Map<String, Bed> _assignments = {};
  Future<void> _pendingSave = Future<void>.value();
  AlertStatistics? _alerts;
  MeasurementHistory? _measurements;
  Timer? _timer;
  int _cursor = 0;
  bool _disposed = false;

  Iterable<Bed> get allBeds => _beds.values;
  AlertStatistics get alertStatistics =>
      _alerts ??= AlertStatistics.fromMeasurements(
        allBeds,
        _rowsOf,
        heart: _settings.heart,
        heartCorrection: _settings.heartCorrection,
        breath: _settings.breath,
      );
  MeasurementHistory get measurementHistory =>
      _measurements ??= MeasurementHistory(
        allBeds,
        _rowsOf,
        heartCorrection: _settings.heartCorrection,
      );

  Future<HubHistory> bedHistory(
    Bed bed,
    RecordRange range,
    bool Function() isCurrent,
  ) {
    final hub = _hubClient;
    if (hub == null) throw StateError('허브 연결 설정을 확인해 주세요.');
    return hub.history(
      bed.label,
      range,
      measurementsSince: bed.measurementsSince,
      isCurrent: isCurrent,
      includeHeartMedian:
          _settings.heartCorrection == HeartCorrection.quarterSwing,
    );
  }

  Future<void> init() async {
    try {
      _assignments = await _assignmentStore.load();
    } catch (_) {
      assignmentLoadError = '저장된 환자 배정 정보를 읽지 못했습니다.';
    }
    try {
      try {
        _settings = await _assignmentStore.loadSettings() ?? MonitorSettings();
      } catch (_) {
        throw const FormatException('저장된 전체 설정을 읽지 못했습니다.');
      }
      if (_settings.fullscreen) {
        try {
          await _applyFullscreen(true);
        } catch (error) {
          debugPrint('전체 화면을 복원하지 못했습니다. $error');
          _settings = _settings.copyWith(fullscreen: false);
        }
      }
      if (!_sourceInjected && _settings.hubUrl != null) {
        _vitals.close();
        _vitals = _sourceFor(_settings);
      }
      for (final entry in await _assignmentStore.loadAlertEntries()) {
        _applyEntry(entry);
      }
      final rooms = await _patientRepository.loadRooms();
      _sourceRooms = {
        for (final entry in rooms.entries)
          entry.key: entry.value.map((bed) => bed.bedNo).toList(),
      };
      for (final bed in rooms.values.expand((beds) => beds)) {
        _sourceBeds[bed.label] = bed;
      }
      for (final bed in _assignments.values.where((bed) => !bed.isVacant)) {
        final numbers = _sourceRooms.putIfAbsent(bed.room, () => []);
        if (!numbers.contains(bed.bedNo)) numbers.add(bed.bedNo);
      }
      final layout = _resolveLayout(_settings);
      // Also retain occupied beds added by a newer workbook or assignment file.
      for (final bed in {..._sourceBeds, ..._assignments}.values) {
        if (bed.isVacant) continue;
        final numbers = layout.putIfAbsent(bed.room, () => []);
        if (!numbers.contains(bed.bedNo)) numbers.add(bed.bedNo);
      }
      _settings = _settings.copyWith(
        floorOverrides: {
          for (final floor in _settings.floorOverrides.keys)
            floor: {
              for (final room in layout.entries)
                if (int.parse(room.key[0]) == floor) room.key: room.value,
            },
        },
      );
      await _vitals.preload(layout.keys, layout);
      _installLayout(layout);
    } catch (error) {
      loadError = error.toString();
    }
    if (_disposed) return;

    loading = false;
    if (loadError == null) {
      await _refreshModules();
      await _scanAlerts();
      if (_disposed) return;
      _startPlayback();
    }
    notifyListeners();
  }

  RoomLayout _resolveLayout(MonitorSettings settings) => {
    for (final room in _sourceRooms.entries)
      if (!settings.floorOverrides.containsKey(int.parse(room.key[0])))
        room.key: List.of(room.value),
    for (final floor in settings.floorOverrides.values)
      for (final room in floor.entries) room.key: List.of(room.value),
  };

  void _installLayout(RoomLayout layout) {
    final rooms = layout.keys.toList()..sort();
    _rooms = {for (final room in rooms) room: layout[room]!..sort()};
    _beds.clear();
    _assignmentRows.clear();
    for (final room in _rooms.entries) {
      for (final number in room.value) {
        final label = '${room.key}-$number';
        final bed =
            _assignments[label] ??
            _sourceBeds[label] ??
            Bed.empty(room.key, number);
        _beds[label] = bed;
        _updateAssignmentRows(bed);
      }
    }
    _alerts = null;
    _measurements = null;
  }

  void _startPlayback() {
    if (_disposed || _timer != null) return;
    if (_vitals.isLive) {
      _timer = Timer.periodic(kLiveTick, (_) {
        if (_ticking) return;
        _ticking = true;
        unawaited(
          _queueSave(() async {
            if (_disposed) return;
            await _vitals.refresh();
            if (_moduleTick++ % 5 == 0) await _refreshModules();
            if (_updateTick++ % 300 == 0) await _checkDashboardUpdate();
            _alerts = null;
            _measurements = null;
            await _scanAlerts();
            _stepAutoUpdate();
            if (!_disposed) notifyListeners();
          }).whenComplete(() => _ticking = false),
        );
      });
      return;
    }
    if (_vitals.maxRowCount == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(
        _queueSave(() async {
          if (_disposed) return;
          _cursor = (_cursor + 1) % _vitals.maxRowCount;
          await _scanAlerts();
          if (!_disposed) notifyListeners();
        }),
      );
    });
  }

  Future<void> _queueSave(Future<void> Function() write) {
    final pending = _pendingSave.then((_) => write());
    _pendingSave = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return pending;
  }

  Future<void> saveAssignment(Bed input) =>
      _queueSave(() => _saveAssignment(input));

  RoomLayout validateSettings(MonitorSettings next) {
    if (assignmentLoadError case final String error) throw StateError(error);
    final layout = _resolveLayout(next);
    for (final bed in _beds.values) {
      if (bed.isVacant || (layout[bed.room]?.contains(bed.bedNo) ?? false)) {
        continue;
      }
      throw StateError(
        '${bed.label} 침상에 환자가 배정되어 있습니다. 호실 설정에서 배정을 해제한 뒤 줄여 주세요.',
      );
    }
    return layout;
  }

  Future<void> saveSettings(MonitorSettings next) => _queueSave(() async {
    // The toolbar manages the local window preference independently of the
    // settings dialog, which may have been opened before a keyboard toggle.
    next = next.copyWith(fullscreen: _settings.fullscreen);
    final layout = validateSettings(next);
    if (!_sourceInjected &&
        (next.hubUrl != _settings.hubUrl ||
            next.hubAccessCode != _settings.hubAccessCode)) {
      _timer?.cancel();
      _timer = null;
      _vitals.close();
      _vitals = _sourceFor(next);
    }
    await _vitals.preload(layout.keys, layout);
    await _assignmentStore.saveSettings(next);
    _settings = next;
    _installLayout(layout);
    _startPlayback();
    await _scanAlerts();
    if (!_disposed) notifyListeners();
  });

  Future<void> toggleFullscreen() => _changeFullscreen();

  Future<void> exitFullscreen() => _changeFullscreen(false);

  Future<void> _changeFullscreen([bool? requested]) => _queueSave(() async {
    final previous = _settings.fullscreen;
    final fullscreen = requested ?? !previous;
    if (fullscreen == previous) return;
    await _applyFullscreen(fullscreen);
    final next = _settings.copyWith(fullscreen: fullscreen);
    try {
      await _assignmentStore.saveSettings(next);
    } catch (_) {
      await _applyFullscreen(previous);
      rethrow;
    }
    _settings = next;
    if (!_disposed) notifyListeners();
  });

  /// Saved ceiling installation + bed placement presets.
  List<LayoutPreset> get layoutPresets => _settings.layoutPresets;

  /// Save [preset], replacing one with the same name.
  Future<void> saveLayoutPreset(LayoutPreset preset) => _savePresets(
    (list) => [
      for (final p in list)
        if (p.name != preset.name) p,
      preset,
    ],
  );

  Future<void> deleteLayoutPreset(String name) => _savePresets(
    (list) => [
      for (final p in list)
        if (p.name != name) p,
    ],
  );

  Future<void> _savePresets(
    List<LayoutPreset> Function(List<LayoutPreset>) change,
  ) => _queueSave(() async {
    if (assignmentLoadError case final String error) throw StateError(error);
    final List<LayoutPreset> presets;
    final MonitorSettings next;
    try {
      presets = change(_settings.layoutPresets);
      next = _settings.copyWith(layoutPresets: presets);
    } on FormatException catch (e) {
      throw StateError(e.message);
    }
    await _assignmentStore.saveSettings(next);
    _settings = next;
    if (!_disposed) notifyListeners();
  });

  Future<void> _saveAssignment(Bed input) async {
    if (assignmentLoadError case final String error) throw StateError(error);
    final previous = _beds[input.label];
    if (previous == null) throw StateError('등록할 베드를 찾을 수 없습니다.');

    final reassigning =
        previous.isVacant ||
        previous.patientId != input.patientId ||
        previous.name.trim() != input.name.trim();
    final since = input.isVacant
        ? null
        : reassigning
        ? DateTime.now().toUtc()
        : previous.measurementsSince;
    final updated = input.withMeasurementStart(since);
    final assignments = {..._assignments, updated.label: updated};
    await _assignmentStore.save(assignments.values);

    _assignments = assignments;
    _beds[updated.label] = updated;
    _updateAssignmentRows(updated);
    _alerts = null;
    _measurements = null;
    await _scanAlerts();
    if (!_disposed) notifyListeners();
  }

  void _updateAssignmentRows(Bed bed) {
    final since = bed.measurementsSince;
    if (since == null || _vitals.isLive) {
      _assignmentRows.remove(bed.label);
      return;
    }
    // The assignment filters displayed rows, while their median is per bed.
    final rows =
        _vitals
            .rowsOf(bed.label)
            .where((row) => row.recordedAt != null)
            .toList()
          ..sort((a, b) => a.recordedAt!.compareTo(b.recordedAt!));
    _assignmentRows[bed.label] = withHeartMedians(
      rows,
    ).where((row) => !row.recordedAt!.isBefore(since)).toList();
  }

  List<VitalRow> _rowsOf(String label) {
    if (_vitals.isLive) {
      // Live rows keep growing, so filter by the assignment start on each read.
      final since = _beds[label]?.measurementsSince;
      final rows = _vitals.rowsOf(label);
      if (since == null) return rows;
      return rows.where((row) {
        final time = row.recordedAt;
        return time != null && !time.isBefore(since);
      }).toList();
    }
    return _assignmentRows[label] ?? _vitals.rowsOf(label);
  }

  VitalRow? vitalFor(Bed bed) {
    if (bed.isVacant) return null;
    if (_vitals.isLive) return _vitals.current(bed.label, 0);
    final rows = _rowsOf(bed.label);
    if (rows.isEmpty) return null;
    final row = rows[_cursor % rows.length];
    final time = row.recordedAt;
    return time == null
        ? row
        : row.withHeartMedian(
            heartMedianBefore(_vitals.rowsOf(bed.label), time),
          );
  }

  /// Older journal entries did not save the median. Recover it from the
  /// available bed history at the recorded measurement time.
  double? journalHeartMedian(Map<String, dynamic> entry) {
    final label = entry['bed'] as String?;
    final stamp = entry['recordedAt'] ?? entry['time'];
    final time = stamp is String ? DateTime.tryParse(stamp) : null;
    if (label == null || time == null) return null;
    return heartMedianBefore(_vitals.rowsOf(label), time);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _vitals.close();
    _hub?.close();
    super.dispose();
  }
}
