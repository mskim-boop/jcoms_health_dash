import 'dart:math' as math;

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../logic/record_range.dart';
import '../theme/app_theme.dart';
import 'record_range_picker.dart';

const _titleStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w700);
const recordSecondaryStyle = TextStyle(
  fontSize: 12,
  color: AppColors.textSecondary,
);
final recordCountFormat = NumberFormat.decimalPattern('ko_KR');
final _dateFormat = DateFormat('yyyy.MM.dd');
final _dateTimeFormat = DateFormat('yyyy.MM.dd HH:mm');

String recordRangeLabel(RecordRange range) {
  final format = range.isCustom ? _dateTimeFormat : _dateFormat;
  final start = format.format(range.start);
  final end = format.format(range.end);
  return start == end ? start : '$start ~ $end';
}

Future<T?> showRecordDialog<T>(BuildContext context, WidgetBuilder builder) =>
    showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(20),
        backgroundColor: AppColors.pageBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: SizedBox(width: 1100, height: 820, child: builder(context)),
      ),
    );

class RecordPage extends StatelessWidget {
  const RecordPage({
    super.key,
    required this.title,
    required this.children,
    this.recordHint,
    this.badgeLabel = '측정 기록 기준',
  });

  final String title;
  final String? recordHint;
  final String badgeLabel;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final badge = Text(
      badgeLabel,
      style: const TextStyle(color: Colors.white, fontSize: 13),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: AppColors.sidebarActiveBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 4,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  recordHint == null
                      ? badge
                      : Tooltip(message: recordHint!, child: badge),
                  const SizedBox(width: 12),
                  IconButton(
                    tooltip: '닫기',
                    color: Colors.white,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ],
    );
  }
}

class RecordFilters extends StatelessWidget {
  const RecordFilters({
    super.key,
    required this.period,
    this.floor,
    required this.range,
    required this.onPeriodChanged,
    required this.onCustomRange,
    this.lastCustom,
    this.onFloorChanged,
    this.extraFilter,
  });

  final RecordPeriod period;
  final int? floor;
  final RecordRange? range;
  final Widget? extraFilter;
  final ValueChanged<RecordPeriod> onPeriodChanged;
  final ValueChanged<RecordRange> onCustomRange;
  final RecordRange? lastCustom;
  final ValueChanged<int>? onFloorChanged;

  Future<void> _pick(BuildContext context) async {
    final selected = await showRecordRangePicker(context, lastCustom ?? range);
    if (context.mounted && selected != null) onCustomRange(selected);
  }

  @override
  Widget build(BuildContext context) {
    final range = this.range;
    final floor = this.floor;
    final onFloorChanged = this.onFloorChanged;
    return RecordCard(
      child: Wrap(
        spacing: 18,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          RecordFilter(
            label: '조회 기간',
            value: period,
            options: {
              for (final option in RecordPeriod.values) option: option.label,
            },
            onChanged: (value) {
              if (value == RecordPeriod.custom) {
                _pick(context);
              } else {
                onPeriodChanged(value);
              }
            },
          ),
          if (floor != null && onFloorChanged != null)
            RecordFilter(
              label: '층',
              value: floor,
              options: {0: '전체 층', for (var i = 1; i <= 7; i++) i: '$i층'},
              onChanged: onFloorChanged,
            ),
          ?extraFilter,
          TextButton.icon(
            onPressed: () => _pick(context),
            icon: const Icon(Icons.calendar_today_outlined, size: 17),
            label: Text(
              range == null ? '날짜와 시간 선택' : recordRangeLabel(range),
              style: const TextStyle(
                fontSize: 14,
                fontFeatures: AppType.tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class RecordFilter<T> extends StatelessWidget {
  const RecordFilter({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppColors.pageBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              borderRadius: BorderRadius.circular(8),
              menuMaxHeight: 376,
              iconEnabledColor: AppColors.floorBtnSelected,
              style: const TextStyle(
                fontFamily: 'NotoSansKR',
                color: AppColors.floorBtnSelected,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
              items: [
                for (final entry in options.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (selected) {
                if (selected != null) onChanged(selected);
              },
            ),
          ),
        ),
      ],
    );
  }
}

class RecordGrid extends StatelessWidget {
  const RecordGrid({
    super.key,
    required this.columns,
    required this.minWidth,
    required this.children,
  });

  final int columns;
  final double minWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 16.0;
        final count = ((constraints.maxWidth + gap) / (minWidth + gap))
            .floor()
            .clamp(1, columns);
        final width = (constraints.maxWidth - gap * (count - 1)) / count;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

class RecordCard extends StatelessWidget {
  const RecordCard({super.key, this.title, this.trailing, required this.child});

  final String? title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(title!, style: _titleStyle),
                ?trailing,
              ],
            ),
            const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    );
  }
}

class RecordSummaryCard extends StatelessWidget {
  const RecordSummaryCard(
    this.label,
    this.value,
    this.icon,
    this.color, {
    super.key,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return RecordCard(
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: recordSecondaryStyle),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class RecordTable extends StatelessWidget {
  const RecordTable({
    super.key,
    required this.columns,
    required this.rows,
    this.firstColumnFlex = 1,
  });

  final List<String> columns;
  final Iterable<List<Widget>> rows;
  final double firstColumnFlex;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(510.0, constraints.maxWidth),
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: {0: FlexColumnWidth(firstColumnFlex)},
              border: const TableBorder(
                horizontalInside: BorderSide(color: AppColors.cardBorder),
              ),
              children: [
                TableRow(
                  decoration: BoxDecoration(
                    color: AppColors.pageBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  children: [
                    for (final column in columns)
                      _cell(
                        Text(
                          column,
                          style: const TextStyle(
                            color: AppColors.floorBtnSelected,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                for (final row in rows)
                  TableRow(children: row.map(_cell).toList()),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _cell(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontSize: 13),
      child: child,
    ),
  );
}

class RecordPagination extends StatelessWidget {
  const RecordPagination({
    super.key,
    required this.page,
    required this.pageCount,
    required this.onPageChanged,
  });

  final int page;
  final int pageCount;
  final ValueChanged<int> onPageChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          IconButton(
            tooltip: '이전 페이지',
            onPressed: page == 0 ? null : () => onPageChanged(page - 1),
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          Text('${page + 1} / $pageCount', style: recordSecondaryStyle),
          IconButton(
            tooltip: '다음 페이지',
            onPressed: page + 1 == pageCount
                ? null
                : () => onPageChanged(page + 1),
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }
}

class RecordEmpty extends StatelessWidget {
  const RecordEmpty({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 100,
    child: Center(
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: recordSecondaryStyle,
      ),
    ),
  );
}
