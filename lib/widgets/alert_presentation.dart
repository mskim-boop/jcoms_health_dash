import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'dashboard_bed.dart';

const alertTimeStyle = TextStyle(
  color: AppColors.textPrimary,
  fontSize: 14,
  fontWeight: FontWeight.w500,
  fontFeatures: [FontFeature.tabularFigures()],
);

class AlertSeverityLabel extends StatelessWidget {
  const AlertSeverityLabel(this.condition, {super.key});

  final BedCondition? condition;

  @override
  Widget build(BuildContext context) {
    final condition = this.condition;
    if (condition == null) {
      return const Align(
        alignment: Alignment.centerLeft,
        child: Text('—', semanticsLabel: '단계 기록 없음', style: alertTimeStyle),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: condition.tint,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(condition.icon, size: 17, color: condition.color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  condition.label,
                  style: TextStyle(
                    color: condition.color,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AlertSeveritySurface extends StatelessWidget {
  const AlertSeveritySurface({
    super.key,
    required this.condition,
    required this.child,
    this.strong = false,
  });

  final BedCondition? condition;
  final Widget child;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final condition = this.condition;
    final accent = switch (condition) {
      BedCondition.danger => AppColors.statusRed,
      BedCondition.caution => AppColors.statusOrange,
      BedCondition.normal => AppColors.statusGreen,
      _ => AppColors.cardBorder,
    };
    final background = condition?.tint ?? AppColors.cardBg;
    final row = DecoratedBox(
      decoration: BoxDecoration(
        color: strong
            ? background
            : Color.lerp(AppColors.cardBg, background, .3),
        border: Border(
          left: BorderSide(color: accent, width: strong ? 5 : 3),
        ),
      ),
      child: child,
    );
    return strong
        ? ClipRRect(borderRadius: BorderRadius.circular(12), child: row)
        : row;
  }
}

final _readingValue = RegExp(r'([+-]?\d+(?:\.\d+)?)( (?:BPM|RPM)\b)');

class AlertReasonText extends StatelessWidget {
  const AlertReasonText(this.reason, {super.key, this.fontSize = 15});

  final String reason;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[];
    var start = 0;
    for (final match in _readingValue.allMatches(reason)) {
      spans.add(TextSpan(text: reason.substring(start, match.start)));
      spans.add(
        TextSpan(
          text: match[1],
          style: TextStyle(fontSize: fontSize + 2, fontWeight: FontWeight.w800),
        ),
      );
      spans.add(TextSpan(text: match[2]));
      start = match.end;
    }
    spans.add(TextSpan(text: reason.substring(start)));
    return Text.rich(
      TextSpan(children: spans),
      style: TextStyle(
        color: AppColors.textPrimary,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.22,
      ),
    );
  }
}

DateTime? alertLocalTime(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;
