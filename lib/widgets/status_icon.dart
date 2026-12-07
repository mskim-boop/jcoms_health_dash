import 'package:flutter/material.dart';

import '../models/vital_level.dart';

/// 심박동/호흡/낙상/산포도 상태 아이콘.
/// assets/icons/{type}_{G|O|R|Gray}.png 파일을 사용한다.
class StatusIcon extends StatelessWidget {
  final String type;
  final VitalLevel level;
  final double size;

  const StatusIcon({
    super.key,
    required this.type,
    required this.level,
    this.size = 18,
  });

  @override
  Widget build(BuildContext context) {
    final asset = 'assets/icons/${type}_${level.suffix}.png';
    return Image.asset(
      asset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
    );
  }
}
