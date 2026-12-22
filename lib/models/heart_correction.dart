enum HeartCorrection { raw, quarterSwing }

/// Offset measured against Garmin during the first four minutes (BPM).
const heartOffsetBpm = 4.67;

/// Median Garmin heart rate in the comparison trial (BPM).
const garminMedianBpm = 84.0;

/// Mean HRS heart rate after applying the offset (BPM).
const offsetHrsMeanBpm = 83.42;

/// Retain 25% of the variation around the offset HRS mean.
const heartSwingFraction = 0.25;

/// Dashboard heart rate at read time. NaN is the dashboard's missing-reading
/// sentinel; a null or zero measurement must never create a synthetic BPM.
double heartRateForDisplay(double? raw, HeartCorrection correction) {
  if (raw == null || raw == 0 || !raw.isFinite) return double.nan;
  if (correction == HeartCorrection.raw) return raw;
  final first = raw + heartOffsetBpm;
  return garminMedianBpm + (first - offsetHrsMeanBpm) * heartSwingFraction;
}
