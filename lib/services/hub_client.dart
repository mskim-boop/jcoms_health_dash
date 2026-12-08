import 'dart:convert';
import 'dart:io';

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

/// One HRS module as the MedicalRadar hub reports it (`GET /api/devices`).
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
class HubClient {
  HubClient(this.baseUrl, {HttpClient? client})
    : _client =
          client ??
          (HttpClient()..connectionTimeout = const Duration(seconds: 2));

  final String baseUrl;
  final HttpClient _client;

  static final serialPattern = RegExp(r'^HRS-\d{4}-\d{4}$');

  Future<Object?> _call(String method, String path, [Object? body]) async {
    final request = await _client
        .openUrl(method, Uri.parse('$baseUrl$path'))
        .timeout(const Duration(seconds: 3));
    if (body != null) {
      request.headers
        ..contentType = ContentType.json
        ..set('X-MedicalRadar-Action', path.split('/').last);
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 5));
    final text = await response.transform(utf8.decoder).join();
    final decoded = text.isEmpty ? null : jsonDecode(text);
    if (response.statusCode != 200) {
      final message = decoded is Map ? decoded['error'] : text;
      throw StateError('허브 요청 실패 (${response.statusCode}): $message');
    }
    return decoded;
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

  void close() => _client.close(force: true);
}
