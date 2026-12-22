enum RecordPeriod {
  day('최근 기록일', 1),
  week('최근 7일', 7),
  month('최근 30일', 30),
  all('전체 기간', null),
  custom('직접 선택', null);

  const RecordPeriod(this.label, this.days);

  final String label;
  final int? days;

  RecordRange? range(DateTime? earliest, DateTime? latest) {
    if (this == custom || earliest == null || latest == null) return null;
    final end = DateTime(latest.year, latest.month, latest.day);
    final days = this.days;
    final start = days == null
        ? DateTime(earliest.year, earliest.month, earliest.day)
        : DateTime(end.year, end.month, end.day - days + 1);
    return RecordRange(start, end);
  }
}

class RecordRange {
  RecordRange(
    this.start,
    this.end, {
    this.firstMinute = 0,
    this.lastMinute = 1439,
    this.minutesPerBucket = 120,
  }) : isCustom = false,
       _exclusiveEnd = DateTime(end.year, end.month, end.day + 1);

  /// Include the entire selected end minute, up to the instant of the query.
  /// Keep the displayed end separate so reopening the picker is lossless.
  RecordRange.custom(this.start, this.end, {required DateTime now})
    : assert(validationError(start, end, now) == null),
      isCustom = true,
      _exclusiveEnd = end.add(const Duration(minutes: 1)).isAfter(now)
          ? now.add(const Duration(microseconds: 1))
          : end.add(const Duration(minutes: 1)),
      firstMinute = minuteOfDay(start),
      lastMinute = minuteOfDay(start) + end.difference(start).inMinutes,
      minutesPerBucket = bucketMinutes(end.difference(start).inMinutes + 1);

  static String? validationError(DateTime start, DateTime end, DateTime now) {
    if (!end.isAfter(start)) return '종료 시각은 시작 시각보다 늦어야 합니다.';
    if (end.isAfter(now)) return '현재 시각 이후는 조회할 수 없습니다.';
    return null;
  }

  static int bucketMinutes(int span) => const [
    1,
    2,
    5,
    10,
    15,
    30,
    60,
    120,
  ].firstWhere((step) => span <= 12 * step, orElse: () => 120);

  final bool isCustom;
  final int firstMinute;
  final int lastMinute;
  final int minutesPerBucket;

  final DateTime start;
  final DateTime end;
  final DateTime _exclusiveEnd;

  DateTime get lastInstant =>
      _exclusiveEnd.subtract(const Duration(microseconds: 1));

  bool contains(DateTime instant) =>
      !instant.isBefore(start) && instant.isBefore(_exclusiveEnd);

  int get dayCount => _dayOffset(end) + 1;
  bool get isSingleDay => dayCount == 1;
  bool get useTimeAxis =>
      isCustom ? end.difference(start) <= const Duration(days: 1) : isSingleDay;
  int get daysPerBucket => (dayCount / 12).ceil();
  int get bucketCount => useTimeAxis
      ? (lastMinute - firstMinute) ~/ minutesPerBucket + 1
      : (dayCount / daysPerBucket).ceil();

  int bucketIndex(DateTime time) {
    if (!useTimeAxis) return _dayOffset(time) ~/ daysPerBucket;
    final elapsed = isCustom
        ? time.difference(start).inMinutes
        : minuteOfDay(time) - firstMinute;
    return elapsed ~/ minutesPerBucket;
  }

  static int minuteOfDay(DateTime time) => time.hour * 60 + time.minute;

  DateTime bucketStart(int index) {
    if (!useTimeAxis) {
      return index == 0
          ? start
          : DateTime(
              start.year,
              start.month,
              start.day + index * daysPerBucket,
            );
    }
    final origin = isCustom
        ? start
        : DateTime(start.year, start.month, start.day, 0, firstMinute);
    return origin.add(Duration(minutes: index * minutesPerBucket));
  }

  int _dayOffset(DateTime date) => DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
}
