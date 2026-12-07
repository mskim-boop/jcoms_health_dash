/// 심박/호흡/낙상/산포도 아이콘 색상 단계.
enum VitalLevel {
  green, // 정상
  orange, // 주의
  red, // 위험
  gray, // 환자 자리비움(부재) 또는 베드 미등록
  blank, // 데이터 없음(‘-’ 표기)
}

extension VitalLevelIcon on VitalLevel {
  /// 아이콘 파일명 접미사 (예: 심박동_G.png)
  String get suffix {
    switch (this) {
      case VitalLevel.green:
        return 'G';
      case VitalLevel.orange:
        return 'O';
      case VitalLevel.red:
        return 'R';
      case VitalLevel.gray:
        return 'Gray';
      case VitalLevel.blank:
        return 'Gray';
    }
  }
}
