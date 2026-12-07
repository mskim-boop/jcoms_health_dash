import '../models/vital_level.dart';
import '../models/monitor_settings.dart';

/// 개발내역 문서의 상태 판정 규칙(8~12번 항목)을 구현한다.
class VitalStatus {
  static VitalLevel heartLevel(
    double bpm, [
    VitalRange range = VitalRange.heartDefault,
  ]) => bpm.isFinite ? range.classify(bpm) : VitalLevel.gray;

  static VitalLevel respLevel(
    double rpm, [
    VitalRange range = VitalRange.breathDefault,
  ]) => rpm.isFinite ? range.classify(rpm) : VitalLevel.gray;

  /// 낙상(H열, x(낙상유무)) 상태 판정.
  /// 2.1 이상: 부재(자리비움), 1.6~2.0: 위험(R), 1.1~1.5: 주의(O), 그 외(1.0 이하 및 음수 노이즈): 정상(G)
  static VitalLevel fallLevel(double value) {
    if (value >= 2.1) return VitalLevel.gray;
    if (value >= 1.6) return VitalLevel.red;
    if (value >= 1.1) return VitalLevel.orange;
    return VitalLevel.green;
  }

  /// 산포도(산소포화도)는 참조 데이터가 없으므로 항상 정상(G) 아이콘.
  static VitalLevel spo2Level() => VitalLevel.green;

  /// 낙상값이 부재(2.1 이상)이면 환자가 베드에 없는 것으로 판단하고
  /// 심박/호흡/산포도/낙상 모두 회색으로 표출한다. (12번 항목)
  static bool isAbsent(double fallValue) => fallValue >= 2.1;

  /// 행(리스트) 대표 상태: 위험 > 주의 > 부재 > 정상 순으로 가장 심각한 상태를 채택한다.
  static VitalLevel worst(List<VitalLevel> levels) {
    if (levels.contains(VitalLevel.red)) return VitalLevel.red;
    if (levels.contains(VitalLevel.orange)) return VitalLevel.orange;
    if (levels.contains(VitalLevel.gray)) return VitalLevel.gray;
    return VitalLevel.green;
  }
}
