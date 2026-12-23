import 'dart:convert';
import 'dart:io';

import '../models/vital_row.dart';
import '../models/heart_correction.dart';
import '../logic/record_range.dart';
import 'hub_client.dart';
import 'hub_access.dart';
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
  LiveVitalService(this.baseUrl, {HttpClient? client, String? accessCode})
    : _access = HubAccess.parse(accessCode),
      _client =
          client ?? HubAccess.clientFor(baseUrl, HubAccess.parse(accessCode)) {
    _hub = HubClient(baseUrl, client: _client, accessCode: accessCode);
  }

  final HubAccess? _access;

  final String baseUrl;
  final HttpClient _client;
  late final HubClient _hub;
  final _heartWindows = <String, HeartMedianWindow>{};
  final _heartTimes = <String, DateTime>{};
  final _current = <String, VitalRow>{};
  final _history = <String, List<VitalRow>>{};
  final _lastTs = <String, String>{};
  final _minute = <String, _MinuteAccumulator>{};
  final _loaded = <String>{};
  final _absentAt = <String, DateTime>{};
  final _judgingSince = <String, DateTime>{};
  String? _error;

  /// An empty room's radar briefly reports "판정중" on stray echoes (site
  /// replay: about every 90 s, mostly 1-7 s). A bed that was 부재 keeps showing
  /// 부재 for this long before it turns into 측정 대기; a person entering is
  /// confirmed as 재실 after 3 s, well inside this hold.
  static const absentHold = Duration(seconds: 10);

  /// Days of per-minute history loaded from the hub database.
  static const historyDays = 30;

  /// Minute rows kept per bed in memory.
  static const historyLimit = historyDays * 1440;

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
      _access?.authorize(request);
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
      final held = _heldAbsent(label, item);
      final row = rowFromHub(item) ?? held;
      if (row == null) continue;
      final ts = item['ts'] as String;
      if (_judgingSince.containsKey(label)) {
        // A held 부재 is shown, not recorded: history keeps the hub's own rows.
        _current[label] = row;
        continue;
      }
      _current[label] = await _withLiveMedian(label, row, ts);
      if (_lastTs[label] == ts) continue;
      _lastTs[label] = ts;
      final minute = ts.substring(0, 16);
      final acc = _minute[label];
      if (acc != null && acc.minute != minute) _append(label, acc.row());
      (acc != null && acc.minute == minute
              ? acc
              : _minute[label] = _MinuteAccumulator(minute))
          .add(row);
    }
    for (final label in _current.keys.where((l) => !_loaded.contains(l))) {
      _loaded.add(label);
      await _loadHistory(label);
    }
  }

  /// Remembers 부재 rows, and while a 부재 bed reports "판정중" for at most
  /// [absentHold] (by hub time) returns a 부재 row for it; otherwise null.
  VitalRow? _heldAbsent(String label, Map<String, dynamic> item) {
    final row = rowFromHub(item);
    final time = item['ts'] is String
        ? DateTime.tryParse((item['ts'] as String).replaceFirst(' ', 'T'))
        : null;
    final judging =
        item['online'] == true &&
        item['fall'] != true &&
        item['presence'] == '판정중' &&
        time != null;
    if (!judging) {
      _judgingSince.remove(label);
      if (row != null && row.fall == LiveFall.absent && time != null) {
        _absentAt[label] = time;
      } else {
        _absentAt.remove(label);
      }
      return null;
    }
    final absentAt = _absentAt[label];
    if (absentAt == null) return null;
    final since = _judgingSince.putIfAbsent(label, () => time);
    if (time.difference(since) >= absentHold || time.isBefore(absentAt)) {
      _absentAt.remove(label);
      _judgingSince.remove(label);
      return null;
    }
    return VitalRow(
      recordedAt: time,
      fall: LiveFall.absent,
      heart: double.nan,
      resp: double.nan,
    );
  }

  Future<VitalRow> _withLiveMedian(
    String label,
    VitalRow row,
    String ts,
  ) async {
    final time = row.recordedAt;
    if (time == null) return row;
    var window = _heartWindows[label];
    final previous = _heartTimes[label];
    var seed = window == null || (previous != null && time.isBefore(previous));
    if (!seed) {
      final hadReadings = !window.isEmpty;
      window.medianBefore(time);
      seed = hadReadings && window.isEmpty;
    }
    if (seed) {
      window = HeartMedianWindow();
      _heartWindows[label] = window;
      try {
        final range = RecordRange.custom(
          time.toLocal().subtract(heartMedianDuration),
          time.toLocal(),
          now: time.toLocal(),
        );
        final history = await _hub.history(label, range);
        for (final sample in history.rows) {
          final stamp = sample.recordedAt!;
          if (stamp.isBefore(time)) window.observe(stamp, sample.heart);
        }
      } catch (_) {
        // A missing seed must not prevent live readings from being displayed.
      }
    }
    _heartTimes[label] = time;
    final median = _lastTs[label] == ts
        ? window!.medianBefore(time)
        : window!.observe(time, row.heart);
    return row.withHeartMedian(median);
  }

  /// Per-minute rows from the hub database for the last [historyDays] days.
  Future<void> _loadHistory(String label) async {
    final from = DateTime.now().subtract(const Duration(days: historyDays));
    final visibleFrom = DateTime(from.year, from.month, from.day);
    final lookback = visibleFrom.subtract(heartMedianDuration);
    final stamp =
        '${lookback.year.toString().padLeft(4, '0')}-${_two(lookback.month)}-${_two(lookback.day)} ${_two(lookback.hour)}:00:00';
    try {
      final request = await _client
          .getUrl(
            Uri.parse('$baseUrl/api/history').replace(
              queryParameters: {
                'label': label,
                'from': stamp,
                'step': '60',
                'limit': '${historyLimit + 60}',
              },
            ),
          )
          .timeout(const Duration(seconds: 3));
      _access?.authorize(request);
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) return;
      final rows = (jsonDecode(body) as Map<String, dynamic>)['rows'] as List;
      final loaded = withHeartMedians([
        for (final item in rows.cast<Map<String, dynamic>>())
          ?rowFromHistory(item),
      ]).where((row) => !row.recordedAt!.isBefore(visibleFrom)).toList();
      // Keep live minutes that arrived while loading.
      final live = _history[label] ?? const <VitalRow>[];
      final last = loaded.isEmpty ? null : loaded.last.recordedAt;
      _history[label] = [
        ...loaded,
        for (final row in live)
          if (last == null || row.recordedAt!.isAfter(last)) row,
      ];
    } catch (_) {
      _loaded.remove(label); // retry on the next refresh
    }
  }

  void _append(String label, VitalRow row) {
    final history = _history.putIfAbsent(label, () => []);
    final time = row.recordedAt!;
    // The preload may already contain the current (partially filled) minute.
    if (history.isNotEmpty && history.last.recordedAt == time) {
      history.removeLast();
    }
    history.add(row.withHeartMedian(heartMedianBefore(history, time)));
    if (history.length > historyLimit) {
      history.removeRange(0, history.length - historyLimit);
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// One `/api/history` row (1 Hz or per minute) as a dashboard row.
  static VitalRow? rowFromHistory(Map<String, dynamic> item) => rowFromHub({
    ...item,
    'online': true,
    'fall': item['fall'] == 1 || item['fall'] == true,
  });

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

/// Live 1 Hz rows of one minute, folded like the hub's `step=60` history.
class _MinuteAccumulator {
  _MinuteAccumulator(this.minute);

  final String minute;
  var _fall = LiveFall.absent;
  var _heart = 0.0, _breath = 0.0;
  var _hearts = 0, _breaths = 0;

  void add(VitalRow row) {
    // Any fall wins; then 재실 (0.0) over 공실 (2.5).
    if (row.fall == LiveFall.suspected ||
        (_fall != LiveFall.suspected && row.fall < _fall)) {
      _fall = row.fall;
    }
    if (row.heart.isFinite && row.heart != 0) {
      _heart += row.heart;
      _hearts++;
    }
    if (row.resp.isFinite) {
      _breath += row.resp;
      _breaths++;
    }
  }

  VitalRow row() => VitalRow(
    recordedAt: DateTime.parse('${minute.replaceFirst(' ', 'T')}:00'),
    fall: _fall,
    heart: _hearts == 0 ? double.nan : _heart / _hearts,
    resp: _breaths == 0 ? double.nan : _breath / _breaths,
  );
}
