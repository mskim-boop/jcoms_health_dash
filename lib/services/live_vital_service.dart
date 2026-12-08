import 'dart:convert';
import 'dart:io';

import '../models/vital_row.dart';
import 'vital_source.dart';

/// Live values from the MedicalRadar hub API (`GET /api/live`).
///
/// The hub reports one row per module each second. A module is matched to a
/// bed by its assignment (label `<room>-<bedNo>`). Hub signals are mapped onto
/// the dashboard's fall scale (see [LiveFall]):
///   낙상의심 → danger (even in an empty room: the radar raises it from the floor),
///   공실 → absent, 판정중 / offline / hub down → no row (측정 대기),
///   재실 without a heart or breath value yet → that vital is NaN (gray).
class LiveVitalService implements VitalSource {
  LiveVitalService(this.baseUrl, {HttpClient? client})
    : _client =
          client ??
          (HttpClient()..connectionTimeout = const Duration(seconds: 2));

  final String baseUrl;
  final HttpClient _client;
  final _current = <String, VitalRow>{};
  final _history = <String, List<VitalRow>>{};
  final _lastTs = <String, String>{};
  String? _error;

  /// Rows kept per bed in memory (one day at 1 Hz).
  static const historyLimit = 86400;

  @override
  bool get isLive => true;

  @override
  String? get error => _error;

  @override
  int get maxRowCount => 0;

  @override
  Future<void> preload(
    Iterable<String> room,
    Map<String, List<int>> roomBedNos,
  ) => refresh();

  @override
  List<VitalRow> rowsOf(String bedLabel) => _history[bedLabel] ?? const [];

  @override
  VitalRow? current(String bedLabel, int cursor) => _current[bedLabel];

  @override
  Future<void> refresh() async {
    final List<dynamic> rows;
    try {
      final request = await _client
          .getUrl(Uri.parse('$baseUrl/api/live'))
          .timeout(const Duration(seconds: 3));
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw HttpException('허브 응답 ${response.statusCode}');
      }
      rows = jsonDecode(body) as List<dynamic>;
    } catch (e) {
      // Never keep showing old values when the hub is unreachable.
      _current.clear();
      _error = '허브에 연결하지 못했습니다 ($baseUrl)';
      return;
    }
    _error = null;
    _current.clear();
    for (final item in rows.cast<Map<String, dynamic>>()) {
      final label = item['label'] as String?;
      if (label == null) continue;
      final row = rowFromHub(item);
      if (row == null) continue;
      _current[label] = row;
      final ts = item['ts'] as String;
      if (_lastTs[label] == ts) continue;
      _lastTs[label] = ts;
      final history = _history.putIfAbsent(label, () => []);
      history.add(row);
      if (history.length > historyLimit) {
        history.removeRange(0, history.length - historyLimit);
      }
    }
  }

  /// One `/api/live` entry as a dashboard row, or null when there is nothing to show.
  static VitalRow? rowFromHub(Map<String, dynamic> item) {
    if (item['online'] != true || item['ts'] == null) return null;
    final presence = item['presence'] as String?;
    final fall = item['fall'] == true
        ? LiveFall.suspected
        : switch (presence) {
            '재실' => LiveFall.normal,
            '공실' => LiveFall.absent,
            _ => null,
          };
    if (fall == null) return null;
    return VitalRow(
      recordedAt: DateTime.tryParse(
        (item['ts'] as String).replaceFirst(' ', 'T'),
      ),
      fall: fall,
      heart: (item['heart'] as num?)?.toDouble() ?? double.nan,
      resp: (item['breath'] as num?)?.toDouble() ?? double.nan,
    );
  }

  @override
  void close() => _client.close(force: true);
}
