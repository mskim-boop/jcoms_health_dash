enum RecordPeriod {
  day('최근 기록일', 1),
  week('최근 7일', 7),
  month('최근 30일', 30),
  all('전체 기간', null);

  const RecordPeriod(this.label, this.days);

  final String label;
  final int? days;

  RecordRange? range(DateTime? earliest, DateTime? latest) {
    if (earliest == null || latest == null) return null;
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
  }) : _exclusiveEnd = DateTime(end.year, end.month, end.day + 1);

  final int firstMinute;
  final int lastMinute;
  final int minutesPerBucket;

  final DateTime start;
  final DateTime end;
  final DateTime _exclusiveEnd;

  bool contains(DateTime instant) =>
      !instant.isBefore(start) && instant.isBefore(_exclusiveEnd);

  int get dayCount => _dayOffset(end) + 1;
  bool get isSingleDay => dayCount == 1;
  int get daysPerBucket => (dayCount / 12).ceil();
  int get bucketCount => isSingleDay
      ? (lastMinute - firstMinute) ~/ minutesPerBucket + 1
      : (dayCount / daysPerBucket).ceil();

  int bucketIndex(DateTime time) => isSingleDay
      ? (minuteOfDay(time) - firstMinute) ~/ minutesPerBucket
      : _dayOffset(time) ~/ daysPerBucket;

  static int minuteOfDay(DateTime time) => time.hour * 60 + time.minute;

  DateTime bucketStart(int index) => isSingleDay
      ? DateTime(
          start.year,
          start.month,
          start.day,
          0,
          firstMinute + index * minutesPerBucket,
        )
      : DateTime(start.year, start.month, start.day + index * daysPerBucket);

  int _dayOffset(DateTime date) => DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
}
