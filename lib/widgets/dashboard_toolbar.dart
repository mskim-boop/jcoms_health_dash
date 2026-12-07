import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/app_theme.dart';

class DashboardToolbar extends StatelessWidget {
  const DashboardToolbar({
    super.key,
    required this.onAlerts,
    required this.onSettings,
  });

  final VoidCallback onAlerts;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.cardBg,
        border: Border.all(color: AppColors.cardBorder),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 6,
        children: [
          Image.asset(
            'assets/icons/jcoms.png',
            width: 145,
            height: 38,
            fit: BoxFit.contain,
            semanticLabel: 'JCOMS',
          ),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const _DashboardClock(),
              OutlinedButton.icon(
                onPressed: onAlerts,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.floorBtnSelected,
                  textStyle: const TextStyle(
                    fontFamily: 'NotoSansKR',
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: const Icon(Icons.notifications_outlined, size: 20),
                label: const Text('최근 알림'),
              ),
              OutlinedButton.icon(
                onPressed: onSettings,
                icon: const Icon(Icons.settings_outlined, size: 20),
                label: const Text('전체 설정'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DashboardClock extends StatefulWidget {
  const _DashboardClock();

  @override
  State<_DashboardClock> createState() => _DashboardClockState();
}

class _DashboardClockState extends State<_DashboardClock> {
  static final _dateTime = DateFormat('yyyy.MM.dd  HH:mm:ss');
  DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.schedule_outlined,
          size: 17,
          color: AppColors.floorBtnSelected,
        ),
        const SizedBox(width: 7),
        Text(
          '현재 시각  ${_dateTime.format(_now)}',
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
