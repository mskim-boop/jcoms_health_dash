// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';

import '../logic/record_range.dart';
import '../theme/app_theme.dart';

final _date = DateFormat('yyyy.MM.dd');
final _time = DateFormat('HH:mm');

Widget _koreanPicker(BuildContext context, Widget? child) =>
    Localizations.override(
      context: context,
      locale: const Locale('ko', 'KR'),
      // ignore: deprecated_member_use
      delegates: GlobalMaterialLocalizations.delegates,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );

Future<RecordRange?> showRecordRangePicker(
  BuildContext context,
  RecordRange? initial,
) => showDialog<RecordRange>(
  context: context,
  builder: (context) => _koreanPicker(context, _RangeDialog(initial)),
);

class _RangeDialog extends StatefulWidget {
  const _RangeDialog(this.initial);
  final RecordRange? initial;

  @override
  State<_RangeDialog> createState() => _RangeDialogState();
}

class _Endpoint {
  final date = TextEditingController();
  final time = TextEditingController();

  void set(DateTime stamp) {
    date.text = _date.format(stamp);
    time.text = _time.format(stamp);
  }

  DateTime? read() {
    if (date.text.trim().length != 10 || time.text.trim().length != 5) {
      return null;
    }
    final day = _date.tryParseStrict(date.text.trim());
    final clock = _time.tryParseStrict(time.text.trim());
    if (day == null || day.year < 1 || clock == null) return null;
    return DateTime(day.year, day.month, day.day, clock.hour, clock.minute);
  }

  void dispose() {
    date.dispose();
    time.dispose();
  }
}

class _RangeDialogState extends State<_RangeDialog> {
  final _start = _Endpoint();
  final _end = _Endpoint();
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final initial = widget.initial;
    if (initial == null || initial.start.isAfter(now)) {
      _start.set(now.subtract(const Duration(hours: 1)));
      _end.set(now);
    } else {
      _start.set(initial.start);
      _end.set(initial.lastInstant.isAfter(now) ? now : initial.lastInstant);
    }
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  void _apply() {
    final start = _start.read();
    final end = _end.read();
    final now = DateTime.now();
    if (start == null || end == null) {
      setState(() => _error = '날짜와 시간을 확인해 주세요. 예시 2026.12.22 09:00');
      return;
    }
    final error = RecordRange.validationError(start, end, now);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, RecordRange.custom(start, end, now: now));
  }

  Widget _preset(String label, {int? hours, bool yesterday = false}) =>
      OutlinedButton(
        onPressed: () {
          final now = DateTime.now();
          final today = DateUtils.dateOnly(now);
          _start.set(
            hours != null
                ? now.subtract(Duration(hours: hours))
                : DateTime(
                    today.year,
                    today.month,
                    today.day - (yesterday ? 1 : 0),
                  ),
          );
          _end.set(
            yesterday ? today.subtract(const Duration(minutes: 1)) : now,
          );
          _clearError();
        },
        child: Text(label),
      );

  Future<void> _chooseDate(_Endpoint value, String label) async {
    final now = DateTime.now();
    final day = _date.tryParseStrict(value.date.text.trim());
    final picked = await showDatePicker(
      context: context,
      builder: _koreanPicker,
      helpText: '$label 날짜 선택',
      firstDate: DateTime(1),
      lastDate: now,
      initialDate: day == null || day.year < 1 || day.isAfter(now) ? now : day,
    );
    if (mounted && picked != null) {
      value.date.text = _date.format(picked);
      _clearError();
    }
  }

  Future<void> _chooseTime(_Endpoint value, String label) async {
    final picked = await showTimePicker(
      context: context,
      builder: _koreanPicker,
      helpText: '$label 시간 선택',
      initialTime: TimeOfDay.fromDateTime(
        _time.tryParseStrict(value.time.text.trim()) ?? DateTime.now(),
      ),
    );
    if (mounted && picked != null) {
      value.time.text = _time.format(
        DateTime(2000, 1, 1, picked.hour, picked.minute),
      );
      _clearError();
    }
  }

  Widget _fields(_Endpoint value, String label) => Row(
    children: [
      Expanded(
        flex: 3,
        child: TextField(
          controller: value.date,
          onChanged: (_) => _clearError(),
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: '$label 날짜',
            hintText: '2026.12.22',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: '$label 날짜 선택',
              icon: const Icon(Icons.calendar_month_outlined),
              onPressed: () => _chooseDate(value, label),
            ),
          ),
        ),
      ),
      const SizedBox(width: 16),
      Expanded(
        flex: 2,
        child: TextField(
          controller: value.time,
          onChanged: (_) => _clearError(),
          textInputAction: value == _start
              ? TextInputAction.next
              : TextInputAction.done,
          onSubmitted: value == _end ? (_) => _apply() : null,
          decoration: InputDecoration(
            labelText: '$label 시간',
            hintText: '09:00',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: '$label 시간 선택',
              icon: const Icon(Icons.schedule_outlined),
              onPressed: () => _chooseTime(value, label),
            ),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('조회 기간 선택', style: AppType.section),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _preset('오늘'),
              _preset('어제', yesterday: true),
              _preset('최근 1시간', hours: 1),
              _preset('최근 24시간', hours: 24),
            ],
          ),
          const SizedBox(height: 24),
          _fields(_start, '시작'),
          const SizedBox(height: 20),
          _fields(_end, '종료'),
          const SizedBox(height: 14),
          Semantics(
            liveRegion: true,
            child: Text(
              _error ?? '24시간제로 입력해 주세요. 종료 시각에 해당하는 분까지 포함합니다.',
              style: TextStyle(
                fontSize: 14,
                color: _error == null
                    ? AppColors.textSecondary
                    : AppColors.statusRed,
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      FilledButton(onPressed: _apply, child: const Text('적용')),
    ],
  );
}
