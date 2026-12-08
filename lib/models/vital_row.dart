/// 측정데이터 CSV 한 행. 심박동 M열, 호흡 K열, 낙상 H열 값을 사용한다.
/// Live hub states on the H-column fall scale used by [VitalStatus.fallLevel].
class LiveFall {
  static const normal = 0.0; // 재실, 낙상 없음
  static const suspected = 1.8; // 낙상의심 → 위험(R)
  static const absent = 2.5; // 공실 → 부재
}

class VitalRow {
  final DateTime? recordedAt; // A열: timestamp
  final double fall; // H열: x(낙상유무)
  final double resp; // K열: dist(호흡)
  final double heart; // M열: rate(심박동)

  const VitalRow({
    this.recordedAt,
    required this.fall,
    required this.resp,
    required this.heart,
  });
}
