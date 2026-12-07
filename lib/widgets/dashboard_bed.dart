import 'package:flutter/material.dart';

import '../logic/vital_status.dart';
import '../models/bed.dart';
import '../models/monitor_settings.dart';
import '../models/vital_level.dart';
import '../models/vital_row.dart';

enum BedCondition {
  danger('위험', Icons.error_rounded, Color(0xFFAA2735), Color(0xFFFDECEF)),
  caution('주의', Icons.warning_rounded, Color(0xFF8D4D05), Color(0xFFFFF2DE)),
  normal(
    '정상',
    Icons.monitor_heart_rounded,
    Color(0xFF126649),
    Color(0xFFE5F5EC),
  ),
  absent('부재', Icons.person_off_rounded, Color(0xFF4D5E83), Color(0xFFEBEFF8)),
  pending(
    '측정 대기',
    Icons.sensors_off_rounded,
    Color(0xFF135E85),
    Color(0xFFE6F2FA),
  ),
  vacant('미배정', Icons.bed_rounded, Color(0xFF515A6C), Color(0xFFEFF1F5));

  const BedCondition(this.label, this.icon, this.color, this.tint);

  final String label;
  final IconData icon;
  final Color color;
  final Color tint;
}

class DashboardBed {
  DashboardBed(this.bed, this.row, this.settings);

  final MonitorSettings settings;

  final Bed bed;
  final VitalRow? row;

  bool get present => row != null && !VitalStatus.isAbsent(row!.fall);

  VitalLevel get heart => present
      ? VitalStatus.heartLevel(row!.heart, settings.heart)
      : VitalLevel.gray;
  VitalLevel get breath => present
      ? VitalStatus.respLevel(row!.resp, settings.breath)
      : VitalLevel.gray;
  VitalLevel get fall =>
      present ? VitalStatus.fallLevel(row!.fall) : VitalLevel.gray;

  late final BedCondition status = _getStatus();

  bool get needsAttention =>
      status == BedCondition.danger || status == BedCondition.caution;

  Iterable<String> get reasons sync* {
    if (!needsAttention) return;
    if (fall.alertText.isNotEmpty) {
      yield '낙상 ${fall.alertText}';
    }
    if (heart.alertText.isNotEmpty) {
      yield '심박 ${heart.alertText} ${formatBedReading(row!.heart)} BPM';
    }
    if (breath.alertText.isNotEmpty) {
      yield '호흡 ${breath.alertText} ${formatBedReading(row!.resp)} RPM';
    }
  }

  BedCondition _getStatus() {
    if (bed.isVacant) return BedCondition.vacant;
    if (row == null) return BedCondition.pending;
    if (!present) return BedCondition.absent;
    return switch (VitalStatus.worst([heart, breath, fall])) {
      VitalLevel.red => BedCondition.danger,
      VitalLevel.orange => BedCondition.caution,
      _ => BedCondition.normal,
    };
  }
}

extension DashboardAlertText on VitalLevel {
  String get alertText => switch (this) {
    VitalLevel.red => '위험',
    VitalLevel.orange => '주의',
    _ => '',
  };
}

String formatBedReading(double value) {
  if (!value.isFinite) return '—';
  final reading = value.toStringAsFixed(1);
  return reading.endsWith('.0')
      ? reading.substring(0, reading.length - 2)
      : reading;
}
