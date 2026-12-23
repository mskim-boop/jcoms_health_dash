import 'dart:collection';

import 'vital_row.dart';

enum HeartCorrection { raw, quarterSwing }

const heartSwingFraction = 0.25;
const heartMedianDuration = Duration(minutes: 10);

bool validHeart(double? value) => value != null && value.isFinite && value != 0;

/// NaN is the dashboard's missing-reading sentinel.
double heartRateForDisplay(
  double? raw,
  HeartCorrection correction, {
  double? median,
}) {
  if (!validHeart(raw)) return double.nan;
  if (correction == HeartCorrection.raw || !validHeart(median)) return raw!;
  return median! + (raw! - median) * heartSwingFraction;
}

/// The raw readings in [time - 10 minutes, time). Call in timestamp order.
/// Keep equal-timestamp readings pending until a later time so they never
/// affect one another. A sorted list makes the median constant-time and
/// bounds insertion/removal work to the size of the rolling window.
class HeartMedianWindow {
  final _samples = Queue<({DateTime time, double heart})>();
  final _sorted = <double>[];
  final _pending = <double>[];
  DateTime? _time;

  bool get isEmpty => _samples.isEmpty && _pending.isEmpty;

  double? medianBefore(DateTime time) {
    assert(_time == null || !time.isBefore(_time!));
    if (_time != null && time.isAfter(_time!)) {
      for (final heart in _pending) {
        _samples.addLast((time: _time!, heart: heart));
        _sorted.insert(_lowerBound(heart), heart);
      }
      _pending.clear();
    }
    _time = time;
    final start = time.subtract(heartMedianDuration);
    while (_samples.isNotEmpty && _samples.first.time.isBefore(start)) {
      _sorted.removeAt(_lowerBound(_samples.removeFirst().heart));
    }
    final middle = _sorted.length ~/ 2;
    if (_sorted.isEmpty) return null;
    return _sorted.length.isOdd
        ? _sorted[middle]
        : (_sorted[middle - 1] + _sorted[middle]) / 2;
  }

  /// Advance the window using a raw value, returning its preceding median.
  double? observe(DateTime time, double heart) {
    final median = medianBefore(time);
    if (validHeart(heart)) _pending.add(heart);
    return median;
  }

  int _lowerBound(double heart) {
    var low = 0;
    var high = _sorted.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_sorted[mid] < heart) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}

/// Annotate chronological rows using raw values only, retaining medians from
/// any earlier context already fetched by the source.
Iterable<VitalRow> withHeartMedians(Iterable<VitalRow> rows) sync* {
  final window = HeartMedianWindow();
  for (final row in rows) {
    final time = row.recordedAt;
    final median = time == null ? null : window.observe(time, row.heart);
    yield row.withHeartMedian(row.heartMedian ?? median);
  }
}

/// Median before an arbitrary timestamp in a bed's chronological history.
/// Used for playback and older journal entries that lack a saved median.
double? heartMedianBefore(List<VitalRow> rows, DateTime time) {
  final start = time.subtract(heartMedianDuration);
  var low = 0;
  var high = rows.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    final stamp = rows[mid].recordedAt;
    if (stamp == null || stamp.isBefore(start)) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  final window = HeartMedianWindow();
  for (var i = low; i < rows.length; i++) {
    final row = rows[i];
    final stamp = row.recordedAt;
    if (stamp == null) continue;
    if (!stamp.isBefore(time)) break;
    window.observe(stamp, row.heart);
  }
  return window.medianBefore(time);
}
