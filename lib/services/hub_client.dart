import 'dart:convert';
import 'dart:io';

import 'package:intl/intl.dart';

import '../logic/record_range.dart';
import '../models/vital_row.dart';
import '../models/heart_correction.dart';
import 'app_update.dart';
import 'hub_access.dart';
import 'live_vital_service.dart';

/// Installation values of a module on a bed (hub `installations` table).
class ModuleInstallation {
  const ModuleInstallation({
    this.heightCm,
    this.tiltDeg,
    this.distanceCm,
    this.mount,
    this.position,
    this.installer,
    this.note,
    this.installedAt,
  });

  /// Mount codes of the hub and their Korean names.
  static const mounts = {
    'wall': '벽',
    'ceiling': '천장',
    'stand': '스탠드',
    'other': '기타',
  };

  final double? heightCm;
  final double? tiltDeg;
  final double? distanceCm;
  final String? mount;
  final String? position;
  final String? installer;
  final String? note;

  /// Set by the hub (`YYYY-MM-DD HH:MM:SS`).
  final String? installedAt;

  static double? _number(Object? v) => v is num ? v.toDouble() : null;

  factory ModuleInstallation.fromJson(Map<String, dynamic> json) =>
      ModuleInstallation(
        heightCm: _number(json['heightCm']),
        tiltDeg: _number(json['tiltDeg']),
        distanceCm: _number(json['distanceCm']),
        mount: json['mount'] as String?,
        position: json['position'] as String?,
        installer: json['installer'] as String?,
        note: json['note'] as String?,
        installedAt: json['installedAt'] as String?,
      );

  Map<String, Object> toJson() => {
    'heightCm': ?heightCm,
    'tiltDeg': ?tiltDeg,
    'distanceCm': ?distanceCm,
    'mount': ?mount,
    'position': ?position,
    'installer': ?installer,
    'note': ?note,
  };

  /// Same values (the installation time is not compared).
  bool sameValues(ModuleInstallation? other) =>
      jsonEncode(toJson()) ==
      jsonEncode((other ?? const ModuleInstallation()).toJson());
}

/// One radar module as the MedicalRadar hub reports it (`GET /api/devices`).
class HubModule {
  const HubModule({
    required this.serial,
    required this.online,
    this.label,
    this.lastSeen,
    this.installation,
  });

  final String serial;
  final bool online;

  /// Bed it is installed on now as `<room>-<bedNo>`, or null.
  final String? label;
  final String? lastSeen;

  /// Current installation values, or null when not installed.
  final ModuleInstallation? installation;

  factory HubModule.fromJson(Map<String, dynamic> json) => HubModule(
    serial: json['serial'] as String,
    online: json['online'] == true,
    label: json['label'] as String?,
    lastSeen: json['lastSeen'] as String?,
    installation: json['installation'] is Map<String, dynamic>
        ? ModuleInstallation.fromJson(
            json['installation'] as Map<String, dynamic>,
          )
        : null,
  );
}

/// Calls the hub API for module management (assignment, history, events).
/// One empty-room (background) learning run on the hub (/api/learn).
class LearnStatus {
  const LearnStatus({
    required this.state,
    required this.message,
    this.error,
    this.progress = 0,
    this.running = false,
    this.floorBaselineDb,
    this.previousFloorBaselineDb,
    this.started,
  });

  /// preparing, capturing, learning, applying, done, failed
  final String state;
  final String message;
  final String? error;
  final double progress;
  final bool running;
  final double? floorBaselineDb;
  final double? previousFloorBaselineDb;
  final String? started;

  bool get done => state == 'done';
  bool get failed => state == 'failed';

  factory LearnStatus.fromJson(Map<String, dynamic> data) {
    final result = data['result'] as Map<String, dynamic>?;
    return LearnStatus(
      state: data['state'] as String,
      message: data['message'] as String? ?? '',
      error: data['error'] as String?,
      progress: (data['progress'] as num?)?.toDouble() ?? 0,
      running: data['running'] as bool? ?? false,
      floorBaselineDb: (result?['floorBaselineDb'] as num?)?.toDouble(),
      previousFloorBaselineDb: (result?['previousFloorBaselineDb'] as num?)
          ?.toDouble(),
      started: data['started'] as String?,
    );
  }
}

/// One module in a hospital-wide firmware update (`GET /api/ota/all`).
class RolloutModule {
  const RolloutModule({
    required this.serial,
    required this.state,
    this.label,
    this.reason,
    this.sent = 0,
    this.total = 0,
    this.fromBuild,
    this.build,
  });

  final String serial;

  /// Bed label (`302-1`), null when the module is not installed.
  final String? label;

  /// pending, updating, confirmed, rolled_back, failed, skipped, not_started
  final String state;

  /// For skipped: offline, no_wireless_update, busy (or the hub's text);
  /// for failed / rolled_back: the hub's error.
  final String? reason;
  final int sent;
  final int total;
  final String? fromBuild;
  final String? build;

  double get progress => total == 0 ? 0 : (sent / total).clamp(0, 1);

  factory RolloutModule.fromJson(Map<String, dynamic> data) => RolloutModule(
    serial: data['serial'] as String,
    label: data['label'] as String?,
    state: data['state'] as String,
    reason: data['reason'] as String?,
    sent: (data['sent'] as num?)?.toInt() ?? 0,
    total: (data['total'] as num?)?.toInt() ?? 0,
    fromBuild: data['fromBuild'] as String?,
    build: data['build'] as String?,
  );
}

/// Hospital-wide firmware update: every module, one after another; the hub
/// stops at the first failure or roll-back (the rest stay `not_started`).
class FirmwareRollout {
  const FirmwareRollout({
    required this.state,
    required this.file,
    required this.modules,
    this.current,
    this.error,
    this.started,
    this.finished,
  });

  /// running, done, stopped, failed
  final String state;
  final String file;
  final List<RolloutModule> modules;

  /// Serial being updated now.
  final String? current;
  final String? error;
  final String? started;
  final String? finished;

  bool get running => state == 'running';
  int count(String moduleState) =>
      modules.where((m) => m.state == moduleState).length;

  factory FirmwareRollout.fromJson(Map<String, dynamic> data) =>
      FirmwareRollout(
        state: data['state'] as String,
        file: data['file'] as String? ?? '',
        current: data['current'] as String?,
        error: data['error'] as String?,
        started: data['started'] as String?,
        finished: data['finished'] as String?,
        modules: [
          for (final m in data['modules'] as List<dynamic>? ?? const [])
            RolloutModule.fromJson(m as Map<String, dynamic>),
        ],
      );
}

/// One network of a module's Wi-Fi list (the hub never returns passwords).
class WifiNetwork {
  const WifiNetwork({required this.ssid, this.password = 'set'});

  final String ssid;

  /// set (stored in the hub), keep (the module keeps its own), open (none)
  final String password;

  factory WifiNetwork.fromJson(Map<String, dynamic> data) => WifiNetwork(
    ssid: data['ssid'] as String,
    password: data['password'] as String? ?? 'set',
  );
}

/// Hub address of one module (`GET /api/hub-address`): the change stored in
/// the hub database and what the module reports.
class ModuleHubAddress {
  const ModuleHubAddress({
    required this.serial,
    this.wantedAddress,
    this.wantedState,
    this.wantedDetail,
    this.updatedAt,
    this.appliedAt,
    this.online = false,
    this.hub,
    this.hubState,
    this.hubFailed,
    this.reportedAt,
  });

  final String serial;

  /// "a.b.c.d:port" the module was sent to; null: no change stored.
  final String? wantedAddress;

  /// pending (not sent yet: module off or busy), applying (sent; the module
  /// restarts and tries the new hub for 120 s), applied (it came back here
  /// on that address), moved (it left and did not come back: the new hub
  /// has it), failed.
  final String? wantedState;

  /// For failed: reverted (nothing at the new address took it, so it came
  /// back to the old one), no answer, firmware has no hub address support,
  /// or a module answer (HUB_ADDR_...). For moved: a note to check the new
  /// hub.
  final String? wantedDetail;
  final String? updatedAt;
  final String? appliedAt;

  // What the module reported last (null before its first report).
  final bool online;

  /// "a.b.c.d:port" the module uses now.
  final String? hub;

  /// none, trial, confirmed, reverted: outcome of its last address change.
  final String? hubState;

  /// Address it could not reach and came back from.
  final String? hubFailed;
  final String? reportedAt;

  bool get hasReport => reportedAt != null;

  factory ModuleHubAddress.fromJson(Map<String, dynamic> data) {
    final wanted = data['wanted'] as Map<String, dynamic>?;
    final module = data['module'] as Map<String, dynamic>?;
    return ModuleHubAddress(
      serial: data['serial'] as String,
      wantedAddress: wanted?['address'] as String?,
      wantedState: wanted?['state'] as String?,
      wantedDetail: wanted?['detail'] as String?,
      updatedAt: wanted?['updatedAt'] as String?,
      appliedAt: wanted?['appliedAt'] as String?,
      online: module?['online'] as bool? ?? false,
      hub: module?['hub'] as String?,
      hubState: module?['hubState'] as String?,
      hubFailed: module?['hubFailed'] as String?,
      reportedAt: module?['at'] as String?,
    );
  }
}

/// A network the module sees (`POST /api/wifi/scan`), strongest first.
class ScannedWifi {
  const ScannedWifi({
    required this.ssid,
    required this.rssi,
    required this.channel,
    required this.secured,
  });

  final String ssid;

  /// dBm at the module.
  final int rssi;
  final int channel;

  /// false: open network (no password).
  final bool secured;

  factory ScannedWifi.fromJson(Map<String, dynamic> data) => ScannedWifi(
    ssid: data['ssid'] as String,
    rssi: (data['rssi'] as num).toInt(),
    channel: (data['channel'] as num).toInt(),
    secured: data['secured'] as bool? ?? true,
  );
}

/// A network to send: [password] null keeps the known one, '' is an open
/// network.
class WifiNetworkInput {
  const WifiNetworkInput(this.ssid, [this.password]);

  final String ssid;
  final String? password;

  Map<String, Object?> toJson() => {
    'ssid': ssid,
    if (password != null) 'password': password,
  };
}

/// Wi-Fi of one module: the list wanted in the hub database and what the
/// module reports (`GET /api/wifi`).
class ModuleWifi {
  const ModuleWifi({
    required this.serial,
    this.wantedId,
    this.wantedState,
    this.wantedDetail,
    this.wantedNetworks = const [],
    this.updatedAt,
    this.appliedAt,
    this.online = false,
    this.ssid,
    this.network,
    this.count,
    this.rssi,
    this.ip,
    this.listId,
    this.reportedAt,
  });

  final String serial;
  final String? wantedId;

  /// pending (module offline or not asked yet), applying (sent, the module
  /// restarts on trial), applied, failed; null: no list stored for it
  final String? wantedState;

  /// For failed: reverted (the module could not reach the hub with that list
  /// and went back), no answer, firmware has no Wi-Fi list support,
  /// WIFI_NETS_UNKNOWN_PASSWORD (a kept password the module does not know),
  /// or another module answer.
  final String? wantedDetail;
  final List<WifiNetwork> wantedNetworks;
  final String? updatedAt;
  final String? appliedAt;

  // What the module reported last (null before its first report).
  final bool online;
  final String? ssid;

  /// 1-based position of [ssid] in the module's list, and the list length.
  final int? network;
  final int? count;

  /// dBm; null while the module is offline.
  final int? rssi;
  final String? ip;
  final String? listId;
  final String? reportedAt;

  bool get hasReport => reportedAt != null;

  factory ModuleWifi.fromJson(Map<String, dynamic> data) {
    final wanted = data['wanted'] as Map<String, dynamic>?;
    final module = data['module'] as Map<String, dynamic>?;
    return ModuleWifi(
      serial: data['serial'] as String,
      wantedId: wanted?['id'] as String?,
      wantedState: wanted?['state'] as String?,
      wantedDetail: wanted?['detail'] as String?,
      wantedNetworks: [
        for (final n in wanted?['networks'] as List<dynamic>? ?? const [])
          WifiNetwork.fromJson(n as Map<String, dynamic>),
      ],
      updatedAt: wanted?['updatedAt'] as String?,
      appliedAt: wanted?['appliedAt'] as String?,
      online: module?['online'] as bool? ?? false,
      ssid: module?['ssid'] as String?,
      network: (module?['network'] as num?)?.toInt(),
      count: (module?['count'] as num?)?.toInt(),
      rssi: (module?['rssi'] as num?)?.toInt(),
      ip: module?['ip'] as String?,
      listId: module?['listId'] as String?,
      reportedAt: module?['at'] as String?,
    );
  }
}

/// Bed-zone geometry of an empty-room profile, in metres (ceiling mount).
const learnGeometryKeys = [
  'height',
  'left',
  'right',
  'front',
  'back',
  'margin',
  'bed_height',
];

class EnginePackage {
  const EnginePackage({
    required this.version,
    required this.note,
    this.published,
  });

  final String version;
  final String note;
  final String? published;

  factory EnginePackage.fromJson(Map<String, dynamic> data) => EnginePackage(
    version: data['version'] as String,
    note: data['note'] as String? ?? '',
    published: data['published'] as String?,
  );
}

class EngineHistoryEntry {
  const EngineHistoryEntry({
    required this.at,
    required this.from,
    this.hasFrom = true,
    required this.to,
    required this.result,
  });

  final String at;
  final String? from;
  final bool hasFrom;
  final String? to;
  final String result;

  factory EngineHistoryEntry.fromJson(Map<String, dynamic> data) =>
      EngineHistoryEntry(
        at: data['at'] as String,
        from: data['from'] as String?,
        hasFrom: data.containsKey('from'),
        to: data['to'] as String?,
        result: data['result'] as String,
      );
}

class EngineInfo {
  const EngineInfo({
    this.active,
    required this.auto,
    this.failed = const [],
    this.lastCheck,
    this.lastError,
    required this.state,
    this.detail = '',
    this.packages = const [],
    this.history = const [],
  });

  final String? active;
  final bool auto;
  final List<String> failed;
  final String? lastCheck;
  final String? lastError;
  final String state;
  final String detail;
  final List<EnginePackage> packages;
  final List<EngineHistoryEntry> history;

  bool get polling => const ['checking', 'testing', 'watching'].contains(state);

  factory EngineInfo.fromJson(Map<String, dynamic> data) {
    final status = data['status'] as Map<String, dynamic>;
    return EngineInfo(
      active: data['active'] as String?,
      auto: data['auto'] as bool,
      failed: List<String>.from(data['failed'] as List),
      lastCheck: data['lastCheck'] as String?,
      lastError: data['lastError'] as String?,
      state: status['state'] as String,
      detail: status['detail'] as String? ?? '',
      packages: [
        for (final package in data['packages'] as List)
          EnginePackage.fromJson(package as Map<String, dynamic>),
      ],
      history: [
        for (final entry in data['history'] as List)
          EngineHistoryEntry.fromJson(entry as Map<String, dynamic>),
      ],
    );
  }
}

class _HubRequestError extends StateError {
  _HubRequestError(this.statusCode, super.message);

  final int statusCode;
}

typedef HubHistory = ({List<VitalRow> rows, int step, bool paged});

class HubClient {
  HubClient(this.baseUrl, {HttpClient? client, String? accessCode})
    : _access = HubAccess.parse(accessCode),
      _client =
          client ?? HubAccess.clientFor(baseUrl, HubAccess.parse(accessCode));

  final String baseUrl;
  final HttpClient _client;

  /// Access code for a hub on another PC (https://), null for this PC's hub.
  final HubAccess? _access;

  /// JCC-2026-0001; HRS-... is how modules were numbered before 2026-12-15 (the hub takes both).
  static final serialPattern = RegExp(r'^(JCC|HRS)-\d{4}-\d{4}$');

  /// Korean text for the hub's known refusals (hub_api.py); null otherwise.
  static String? explainHubError(String message) {
    const known = {
      'module is not connected':
          '모듈이 허브에 연결되어 있지 않습니다. 모듈 전원과 Wi‑Fi를 확인한 뒤 다시 시도해 주세요.',
      'module has not connected since the hub started':
          '허브가 시작된 뒤 이 모듈이 아직 연결되지 않았습니다. 모듈 전원과 Wi‑Fi를 확인해 주세요.',
      'install the module on a bed first': '먼저 모듈을 이 침대에 설치하고 저장해 주세요.',
      'an update or a learning run of this module is already running':
          '이 모듈은 이미 빈방 학습 또는 펌웨어 업데이트 중입니다.',
      'empty-room learning of this module is running': '이 모듈은 빈방 학습 중입니다.',
      'an update of this module is already running': '이 모듈은 펌웨어 업데이트 중입니다.',
      'an engine change is already running': '레이더 엔진 변경이 이미 진행 중입니다.',
      "the kit's engine is running; there is nothing to go back to":
          '기본 엔진을 사용 중입니다. 되돌릴 이전 엔진이 없습니다.',
      'auto must be true or false': '자동 적용 설정이 올바르지 않습니다.',
    };
    for (final entry in known.entries) {
      if (message.startsWith(entry.key)) return entry.value;
    }
    final missingEngine = RegExp(
      r'^engine (.+) is not on this hub$',
    ).firstMatch(message);
    if (missingEngine != null) {
      return '허브에 엔진 ${missingEngine[1]} 파일이 없습니다.';
    }
    const firmware = {
      'a hospital-wide update is already running': '전체 펌웨어 업데이트가 이미 진행 중입니다.',
      'no modules are registered in the hub yet': '허브에 등록된 모듈이 없습니다.',
      'cannot read': '펌웨어 파일을 읽을 수 없습니다. 파일 경로를 확인해 주세요.',
      'not an ESP32 application image':
          '펌웨어 파일이 아닙니다. hrs_com3_wifi 빌드의 .bin 파일을 선택해 주세요.',
      'image has no wireless-update support':
          '이 펌웨어는 무선 업데이트를 지원하지 않아 설치 후 되돌릴 수 없습니다. 다른 파일을 선택해 주세요.',
      'image is ': '펌웨어 파일이 너무 큽니다.',
      'a Wi-Fi change of this module is in progress':
          '이 모듈은 Wi‑Fi 설정을 바꾸는 중입니다. 잠시 뒤 다시 시도해 주세요.',
      'networks:': 'Wi‑Fi는 1~3개까지 입력할 수 있습니다.',
      'ssid:': 'Wi‑Fi 이름(SSID)은 1~32바이트여야 합니다.',
      'password:': 'Wi‑Fi 암호는 8~63자(또는 64자리 16진수)이거나, 암호 없는 망이면 비워 두어야 합니다.',
      'unknown modules': '허브에 등록되지 않은 모듈이 있습니다.',
      'firmware has no Wi-Fi list support':
          '이 모듈의 펌웨어는 Wi‑Fi 검색·목록을 지원하지 않습니다. 펌웨어를 업데이트해 주세요.',
      'the module did not answer the Wi-Fi scan':
          '모듈이 Wi‑Fi 검색에 응답하지 않았습니다. 잠시 뒤 다시 시도해 주세요.',
      'an update, a learning run or a Wi-Fi change of this module is running':
          '이 모듈은 업데이트·학습·Wi‑Fi 변경 중입니다. 끝난 뒤 다시 시도해 주세요.',
      'nothing answers at':
          '그 주소에서 허브가 응답하지 않습니다. 새 허브를 먼저 켜고 방화벽(TCP 55011)을 연 뒤 다시 시도해 주세요.',
      'address:': '허브 주소는 192.168.0.10 같은 IPv4 주소여야 합니다.',
      'port:': '포트는 1~65535 사이여야 합니다(기본 55011).',
      'serials:': '모듈을 하나 이상 선택해 주세요.',
      'HUB_ADDR_SAME': '모듈이 이미 그 주소를 쓰고 있습니다.',
      'HUB_ADDR_BUSY': '모듈이 업데이트 중이라 지금은 바꿀 수 없습니다.',
      'HUB_ADDR_TRIAL_PENDING': '모듈이 다른 설정을 시험하는 중입니다. 2분쯤 뒤 다시 시도해 주세요.',
      'HUB_ADDR_STORE_FAILED': '모듈에 저장 공간이 부족해 주소를 저장하지 못했습니다.',
      'WIFI_SCAN_BUSY': '모듈이 업데이트 중이라 지금은 검색할 수 없습니다.',
      'WIFI_SCAN_FAILED': '모듈이 Wi‑Fi 검색에 실패했습니다. 다시 시도해 주세요.',
      'body larger than': '펌웨어 파일이 너무 큽니다.',
    };
    // module answers come as "module: <reason>"
    final reason = message.startsWith('module: ')
        ? message.substring('module: '.length)
        : message;
    for (final entry in firmware.entries) {
      if (reason.startsWith(entry.key)) return entry.value;
    }
    if (message.contains('may not use this hub')) {
      return '이 PC는 허브 사용이 허용되지 않았습니다. 허브를 --api-allow에 이 PC 주소를 넣어 다시 시작해 주세요.';
    }
    if (message.contains('wrong or missing hub access code')) {
      return '허브 접속 코드가 맞지 않습니다. 허브 PC의 data\\api-tls\\dashboard-access-code.txt 한 줄을 전체 설정에 다시 붙여 넣어 주세요.';
    }
    if (message.contains('use https://')) {
      return '다른 PC의 허브에는 https://로 접속하세요. 전체 설정의 허브 주소를 https://로 바꾸고 허브 접속 코드를 넣어 주세요.';
    }
    if (message.startsWith('geometry')) {
      return '침대 배치 값이 올바르지 않습니다. 기본값으로 되돌린 뒤 다시 배치해 주세요.';
    }
    return null;
  }

  /// [wait]: how long to wait for the hub's answer (a Wi-Fi scan waits for
  /// the module, about 6 s and at most 20 s).
  Future<Object?> _call(
    String method,
    String path, [
    Object? body,
    Duration wait = const Duration(seconds: 5),
  ]) async {
    final request = await _client
        .openUrl(method, Uri.parse('$baseUrl$path'))
        .timeout(const Duration(seconds: 3));
    _access?.authorize(request);
    if (body != null) {
      // The hub reads exactly Content-Length bytes: send a sized body, not
      // HttpClient's default chunked encoding (which arrives as an empty body).
      final bytes = utf8.encode(jsonEncode(body));
      request.headers
        ..contentType = ContentType.json
        ..contentLength = bytes.length
        ..set('X-MedicalRadar-Action', path.split('/').last);
      request.add(bytes);
    }
    final response = await request.close().timeout(wait);
    final text = await response.transform(utf8.decoder).join();
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        if (response.statusCode == 200) rethrow;
      }
    }
    if (response.statusCode != 200) {
      final message = '${decoded is Map ? decoded['error'] : text}';
      throw _HubRequestError(
        response.statusCode,
        explainHubError(message) ??
            '허브 요청 실패 (${response.statusCode}): $message',
      );
    }
    return decoded;
  }

  // hub_api.HISTORY_LIMIT applies to rows, including when step is 60.
  static const historyLimit = 7 * 86400;
  static final _stamp = DateFormat('yyyy-MM-dd HH:mm:ss', 'en_US');

  /// Fetch a separate snapshot without replacing the live rolling history.
  Future<HubHistory> history(
    String label,
    RecordRange range, {
    DateTime? measurementsSince,
    bool Function()? isCurrent,
    int limit = historyLimit,
    bool includeHeartMedian = false,
  }) async {
    final step = range.end.difference(range.start) > const Duration(hours: 4)
        ? 60
        : 1;
    final rows = <VitalRow>[];
    final pageSize = limit.clamp(1, historyLimit);
    final until = range.lastInstant;
    var from = range.start;
    final since = measurementsSince?.toLocal();
    if (since != null && since.isAfter(from)) {
      // Do not include a second or minute shared with a previous assignment.
      final bucket = DateTime(
        since.year,
        since.month,
        since.day,
        since.hour,
        since.minute,
        step == 1 ? since.second : 0,
      );
      from = bucket.isBefore(since)
          ? bucket.add(Duration(seconds: step))
          : bucket;
    }
    final visibleFrom = from;
    if (includeHeartMedian) from = from.subtract(heartMedianDuration);
    var paged = false;
    while (!from.isAfter(until)) {
      // Bound work on archived data too (the hub unpacks it before LIMIT).
      final windowEnd = from
          .add(const Duration(days: LiveVitalService.historyDays))
          .subtract(const Duration(seconds: 1));
      final to = windowEnd.isBefore(until) ? windowEnd : until;
      final path = Uri(
        path: '/api/history',
        queryParameters: {
          'label': label,
          'from': _stamp.format(from),
          'to': _stamp.format(to),
          'limit': '$pageSize',
          'step': '$step',
        },
      );
      final data =
          await _call('GET', path.toString(), null, const Duration(seconds: 30))
              as Map<String, dynamic>;
      if (isCurrent != null && !isCurrent()) {
        // The user closed the view or picked another period. Stop paging
        // without returning a partial report.
        throw StateError('측정 기록 조회가 취소되었습니다.');
      }
      final page = (data['rows'] as List).cast<Map<String, dynamic>>();
      for (final item in page) {
        final row = LiveVitalService.rowFromHistory(item);
        final time = row?.recordedAt;
        if (row != null &&
            time != null &&
            !time.isBefore(from) &&
            !time.isAfter(to)) {
          rows.add(row);
        }
      }
      if (page.length >= pageSize) {
        // Use the raw cursor even if the last row was 판정중 and filtered out.
        final last = DateTime.parse(page.last['ts'] as String);
        if (last.isBefore(from) || last.isAfter(to)) {
          throw const FormatException('허브의 기록 시각이 조회 범위를 벗어났습니다.');
        }
        from = last.add(Duration(seconds: step));
      } else {
        if (to == until) break;
        from = to.add(const Duration(seconds: 1));
      }
      if (!from.isAfter(until)) paged = true;
    }
    final visible = includeHeartMedian
        ? withHeartMedians(
            rows,
          ).where((row) => !row.recordedAt!.isBefore(visibleFrom)).toList()
        : rows;
    return (rows: visible, step: step, paged: paged);
  }

  Future<List<HubModule>> modules() async {
    final rows = await _call('GET', '/api/devices') as List<dynamic>;
    return [
      for (final row in rows) HubModule.fromJson(row as Map<String, dynamic>),
    ];
  }

  /// Install [serial] on room-bed from now on with [values]; the hub ends the
  /// module's previous installation and the bed's current one.
  Future<void> install(
    String serial,
    String room,
    int bedNo, [
    ModuleInstallation values = const ModuleInstallation(),
  ]) => _call('POST', '/api/install', {
    'serial': serial,
    'room': room,
    'bedNo': bedNo,
    ...values.toJson(),
  });

  Future<void> unassign(String serial) =>
      _call('POST', '/api/uninstall', {'serial': serial});

  /// Last learning run of [serial] (null when none since the hub started)
  /// and the geometry of the profile it uses now.
  Future<({LearnStatus? job, Map<String, double>? geometry})> learnStatus(
    String serial,
  ) async {
    final data =
        await _call(
              'GET',
              '/api/learn?serial=${Uri.encodeQueryComponent(serial)}',
            )
            as Map<String, dynamic>;
    final job = data['job'] as Map<String, dynamic>?;
    final geometry = data['geometry'] as Map<String, dynamic>?;
    return (
      job: job == null ? null : LearnStatus.fromJson(job),
      geometry: geometry?.map((k, v) => MapEntry(k, (v as num).toDouble())),
    );
  }

  /// Start empty-room learning of an installed, connected module.
  Future<LearnStatus> startLearn(
    String serial,
    Map<String, double> geometry,
  ) async => LearnStatus.fromJson(
    // The hub waits up to 15 s for a module that is reconnecting.
    await _call('POST', '/api/learn', {
          'serial': serial,
          'geometry': geometry,
        }, const Duration(seconds: 25))
        as Map<String, dynamic>,
  );

  /// Last hospital-wide firmware update (null when none since the hub
  /// started).
  Future<FirmwareRollout?> rolloutStatus() async {
    try {
      return FirmwareRollout.fromJson(
        await _call('GET', '/api/ota/all') as Map<String, dynamic>,
      );
    } on StateError catch (error) {
      if (error.message.contains('(404)')) return null;
      rethrow;
    }
  }

  /// Returns null only for a hub that does not implement engine updates.
  Future<EngineInfo?> engineStatus() async {
    try {
      return EngineInfo.fromJson(
        await _call('GET', '/api/engine') as Map<String, dynamic>,
      );
    } on _HubRequestError catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Null means the connected hub does not implement fall sensitivity.
  Future<int?> fallLevel() async {
    try {
      return _readFallLevel(await _call('GET', '/api/fall-level'));
    } on _HubRequestError catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<int> setFallLevel(int level) async {
    if (level < 1 || level > 4) {
      throw ArgumentError.value(level, 'level');
    }
    try {
      final saved = _readFallLevel(
        await _call('POST', '/api/fall-level', {'level': level}),
      );
      if (saved != level) {
        throw StateError('허브가 요청한 낙상 민감도를 적용하지 않았습니다.');
      }
      return saved;
    } on _HubRequestError catch (error) {
      throw StateError(switch (error.statusCode) {
        404 => '이 허브는 낙상 민감도를 지원하지 않습니다 (허브 업데이트 필요)',
        400 => '허브가 낙상 민감도 설정을 거부했습니다. 다시 확인해 주세요.',
        _ => '낙상 민감도 저장에 실패했습니다 (오류 ${error.statusCode}).',
      });
    }
  }

  static int _readFallLevel(Object? data) {
    if (data case {'level': final int level} when level >= 1 && level <= 4) {
      return level;
    }
    throw const FormatException('허브의 낙상 민감도 응답이 올바르지 않습니다.');
  }

  Future<EngineInfo> setEngineAuto(bool auto) async => EngineInfo.fromJson(
    await _call('POST', '/api/engine/settings', {'auto': auto})
        as Map<String, dynamic>,
  );

  Future<void> checkEngine() async => _call('POST', '/api/engine/check', {});

  Future<void> applyEngine(String version) async =>
      _call('POST', '/api/engine/apply', {'version': version});

  Future<void> rollbackEngine() async =>
      _call('POST', '/api/engine/rollback', {});

  /// Send a firmware image to the hub, which keeps it on its own PC; the
  /// answer's path is what [startRollout] takes. Works for a dashboard on
  /// another PC too.
  Future<String> uploadFirmware(List<int> bytes, String name) async {
    final request = await _client
        .openUrl('POST', Uri.parse('$baseUrl/api/firmware'))
        .timeout(const Duration(seconds: 3));
    _access?.authorize(request);
    request.headers
      ..contentType = ContentType.binary
      ..contentLength = bytes.length
      ..set('X-MedicalRadar-Action', 'firmware')
      ..set('X-File-Name', Uri.encodeComponent(name));
    request.add(bytes);
    final response = await request.close().timeout(const Duration(seconds: 60));
    final text = await response.transform(utf8.decoder).join();
    final decoded = text.isEmpty ? null : jsonDecode(text);
    if (response.statusCode != 200) {
      final message = '${decoded is Map ? decoded['error'] : text}';
      throw StateError(
        explainHubError(message) ??
            '허브 요청 실패 (${response.statusCode}): $message',
      );
    }
    return (decoded as Map<String, dynamic>)['path'] as String;
  }

  /// Latest dashboard build on the hub; null when none was uploaded.
  Future<DashboardRelease?> dashboardRelease() async =>
      DashboardRelease.fromJson(
        await _call('GET', '/api/dashboard') as Map<String, dynamic>,
      );

  /// Download [release] into [target]; [progress] gets the bytes so far.
  /// The size must match (the installer checks the SHA-256 too).
  Future<void> downloadDashboard(
    DashboardRelease release,
    File target, {
    void Function(int received)? progress,
  }) async {
    final request = await _client
        .openUrl('GET', Uri.parse('$baseUrl/api/dashboard/file'))
        .timeout(const Duration(seconds: 3));
    _access?.authorize(request);
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      final text = await response.transform(utf8.decoder).join();
      throw StateError('업데이트 파일을 받지 못했습니다 (${response.statusCode}): $text');
    }
    await target.parent.create(recursive: true);
    final sink = target.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        progress?.call(received);
      }
    } finally {
      await sink.close();
    }
    if (received != release.size) {
      await target.delete();
      throw StateError(
        '업데이트 파일 크기가 맞지 않습니다 ($received / ${release.size} 바이트). 다시 시도해 주세요.',
      );
    }
  }

  /// Update every module of the hospital with the firmware file at [path]
  /// (a path on the hub's PC), one module after another.
  Future<FirmwareRollout> startRollout(String path) async =>
      FirmwareRollout.fromJson(
        await _call('POST', '/api/ota/all', {'path': path})
            as Map<String, dynamic>,
      );

  /// Wi-Fi list and signal of one module.
  Future<ModuleWifi> wifi(String serial) async => ModuleWifi.fromJson(
    await _call('GET', '/api/wifi?serial=${Uri.encodeQueryComponent(serial)}')
        as Map<String, dynamic>,
  );

  /// Networks [serial] sees now, strongest first (takes about 5 s; the
  /// module keeps measuring). A module between two connections is waited for
  /// up to 15 s by the hub.
  Future<List<ScannedWifi>> scanWifi(String serial) async {
    final data =
        await _call(
              'POST',
              '/api/wifi/scan',
              {'serial': serial},
              const Duration(seconds: 45),
            ) // reconnect wait 15 s + scan up to 20 s
            as Map<String, dynamic>;
    return [
      for (final n in data['networks'] as List<dynamic>)
        ScannedWifi.fromJson(n as Map<String, dynamic>),
    ];
  }

  /// Hub address of one module.
  Future<ModuleHubAddress> hubAddress(String serial) async =>
      ModuleHubAddress.fromJson(
        await _call(
              'GET',
              '/api/hub-address?serial=${Uri.encodeQueryComponent(serial)}',
            )
            as Map<String, dynamic>,
      );

  /// Hub address of every module the hub knows.
  Future<List<ModuleHubAddress>> hubAddressAll() async => [
    for (final row in await _call('GET', '/api/hub-address') as List<dynamic>)
      ModuleHubAddress.fromJson(row as Map<String, dynamic>),
  ];

  /// Send [serials] to the hub at [address]:[port]. The hub refuses an
  /// address where nothing answers unless [force]; a module that cannot reach
  /// the new hub comes back on its own after about 2 minutes. [address] null
  /// forgets a stored change.
  Future<List<ModuleHubAddress>> setHubAddress(
    List<String> serials,
    String? address, {
    int port = 55011,
    bool force = false,
  }) async => [
    for (final row
        in await _call('POST', '/api/hub-address', {
              'serials': serials,
              'address': address,
              if (address != null) 'port': port,
              if (force) 'force': true,
            })
            as List<dynamic>)
      ModuleHubAddress.fromJson(row as Map<String, dynamic>),
  ];

  /// Wi-Fi of every module the hub knows.
  Future<List<ModuleWifi>> wifiAll() async => [
    for (final row in await _call('GET', '/api/wifi') as List<dynamic>)
      ModuleWifi.fromJson(row as Map<String, dynamic>),
  ];

  /// Store a Wi-Fi list (1-3 networks, in the order the module tries them)
  /// for [serials]; the hub brings each module to it now or when it connects.
  Future<List<ModuleWifi>> setWifi(
    List<String> serials,
    List<WifiNetworkInput> networks,
  ) async => [
    for (final row
        in await _call('POST', '/api/wifi', {
              'serials': serials,
              'networks': [for (final n in networks) n.toJson()],
            })
            as List<dynamic>)
      ModuleWifi.fromJson(row as Map<String, dynamic>),
  ];

  void close() => _client.close(force: true);
}
