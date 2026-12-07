import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/app_theme.dart';
import 'dashboard_bed.dart';
import 'record_page.dart';

final _recordedTime = DateFormat('yyyy.MM.dd HH:mm:ss');

class PriorityBedsDialog extends StatelessWidget {
  PriorityBedsDialog({super.key, required List<DashboardBed> readings})
    : readings = [...readings]..sort(_compare);

  final List<DashboardBed> readings;

  static int _compare(DashboardBed a, DashboardBed b) {
    final severity = a.status.index.compareTo(b.status.index);
    if (severity != 0) return severity;
    final floor = a.bed.floor.compareTo(b.bed.floor);
    if (floor != 0) return floor;
    final room = a.bed.room.compareTo(b.bed.room);
    return room != 0 ? room : a.bed.bedNo.compareTo(b.bed.bedNo);
  }

  @override
  Widget build(BuildContext context) => RecordPage(
    title: '전체 층 우선 확인',
    badgeLabel: '목록을 연 시점의 재생 기록',
    children: [
      if (readings.isEmpty)
        const RecordCard(
          child: RecordEmpty(message: '이 시점에 위험·주의로 표시된 침상이 없습니다.'),
        )
      else
        RecordCard(
          child: Material(
            color: Colors.transparent,
            child: Column(
              children: [
                for (final (index, reading) in readings.indexed) ...[
                  if (index > 0)
                    const Divider(color: AppColors.cardBorder, height: 1),
                  _PriorityRow(reading: reading),
                ],
              ],
            ),
          ),
        ),
    ],
  );
}

class _PriorityRow extends StatelessWidget {
  const _PriorityRow({required this.reading});

  final DashboardBed reading;

  @override
  Widget build(BuildContext context) {
    final bed = reading.bed;
    final status = reading.status;
    final recordedAt = reading.row?.recordedAt;
    final record = recordedAt == null
        ? '기록 시각 미상'
        : '기록 ${_recordedTime.format(recordedAt.toLocal())}';
    return ListTile(
      key: ValueKey('priority-${bed.label}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      leading: Icon(status.icon, color: status.color, size: 28),
      title: Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            status.label,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: status.color,
            ),
          ),
          Text(
            '${bed.floor}층 · ${bed.label}호',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
          Text(
            bed.name,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            reading.reasons.join('  ·  '),
            style: const TextStyle(
              fontSize: 16,
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            record,
            style: const TextStyle(fontSize: 13, color: Color(0xFF4C6076)),
          ),
        ],
      ),
      trailing: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '침상 보기',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.floorBtnSelected,
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: AppColors.floorBtnSelected),
        ],
      ),
      onTap: () => Navigator.pop(context, bed),
    );
  }
}
