import 'dart:convert';
import 'dart:io';

/// One HRS module as the MedicalRadar hub reports it (`GET /api/devices`).
class HubModule {
  const HubModule({
    required this.serial,
    required this.online,
    this.label,
    this.lastSeen,
  });

  final String serial;
  final bool online;

  /// Assigned bed as `<room>-<bedNo>`, or null.
  final String? label;
  final String? lastSeen;

  factory HubModule.fromJson(Map<String, dynamic> json) => HubModule(
    serial: json['serial'] as String,
    online: json['online'] == true,
    label: json['label'] as String?,
    lastSeen: json['lastSeen'] as String?,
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

  /// Put [serial] on room-bed; a module already there is unassigned by the hub.
  Future<void> assign(String serial, String room, int bedNo) => _call(
    'POST',
    '/api/assign',
    {'serial': serial, 'room': room, 'bedNo': bedNo},
  );

  Future<void> unassign(String serial) => _call('POST', '/api/assign', {
    'serial': serial,
    'room': null,
    'bedNo': null,
  });

  void close() => _client.close(force: true);
}
