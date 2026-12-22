// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../logic/vital_status.dart';
import '../models/bed.dart';
import '../models/heart_correction.dart';
import '../models/monitor_settings.dart';
import '../models/vital_level.dart';
import '../models/vital_row.dart';
import '../theme/app_theme.dart';

enum BedCondition {
  danger(
    '위험',
    Icons.error_rounded,
    AppColors.statusRed,
    AppColors.riskSurface,
    AppColors.riskBorder,
  ),
  caution(
    '주의',
    Icons.warning_rounded,
    AppColors.statusOrange,
    AppColors.watchSurface,
    AppColors.watchBorder,
  ),
  normal(
    '정상',
    Icons.monitor_heart_rounded,
    AppColors.statusGreen,
    AppColors.okSurface,
    AppColors.okBorder,
  ),
  absent(
    '부재',
    Icons.person_off_rounded,
    AppColors.statusGray,
    AppColors.awaySurface,
    AppColors.awayBorder,
  ),
  pending(
    '측정 대기',
    Icons.sensors_off_rounded,
    AppColors.waitInk,
    AppColors.waitSurface,
    AppColors.waitBorder,
  ),
  vacant(
    '미배정',
    Icons.bed_rounded,
    AppColors.statusVacant,
    AppColors.emptySurface,
    AppColors.emptyBorder,
  );

  const BedCondition(this.label, this.icon, this.color, this.tint, this.border);
  final String label;
  final IconData icon;
  final Color color;
  final Color tint;
  final Color border;
}

class DashboardBed {
  DashboardBed(this.bed, this.row, this.settings);

  final MonitorSettings settings;

  final Bed bed;
  final VitalRow? row;

  bool get present => row != null && !VitalStatus.isAbsent(row!.fall);

  bool get heartCorrected =>
      settings.heartCorrection == HeartCorrection.quarterSwing;

  double get heartReading => heartRateForDisplay(
    row?.heart,
    settings.heartCorrection,
    median: row?.heartMedian,
  );

  String get formattedHeart => heartCorrected && heartReading.isFinite
      ? heartReading.toStringAsFixed(1)
      : formatBedReading(heartReading);

  VitalLevel get heart => present
      ? VitalStatus.heartLevel(heartReading, settings.heart)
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
      yield '낙상 ${fall.fallAlertText}';
    }
    if (heart.alertText.isNotEmpty) {
      yield '심박 ${heart.alertText} $formattedHeart BPM';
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
  String get fallAlertText => this == VitalLevel.red ? '의심' : alertText;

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
