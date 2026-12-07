import 'vital_level.dart';

/// Four boundaries partition every reading, including fractional values.
class VitalRange {
  const VitalRange(
    this.lowDanger,
    this.lowNormal,
    this.highNormal,
    this.highDanger,
  );

  static const heartDefault = VitalRange(60, 70, 85, 94);
  static const breathDefault = VitalRange(10, 15, 25, 30);

  final double lowDanger;
  final double lowNormal;
  final double highNormal;
  final double highDanger;

  List<double> get boundaries => [lowDanger, lowNormal, highNormal, highDanger];

  bool get isValid =>
      boundaries.every((v) => v.isFinite && v >= 0) &&
      lowDanger < lowNormal &&
      lowNormal <= highNormal &&
      highNormal < highDanger;

  VitalLevel classify(double value) {
    if (value >= lowNormal && value <= highNormal) return VitalLevel.green;
    if (value >= lowDanger && value <= highDanger) return VitalLevel.orange;
    return VitalLevel.red;
  }

  factory VitalRange.fromJson(dynamic data) {
    if (data is! List || data.length != 4 || !data.every((v) => v is num)) {
      throw const FormatException('측정 기준 형식이 올바르지 않습니다.');
    }
    final values = data.cast<num>().map((v) => v.toDouble()).toList();
    return VitalRange(values[0], values[1], values[2], values[3]);
  }
}

typedef RoomLayout = Map<String, List<int>>;

class MonitorSettings {
  MonitorSettings({
    this.heart = VitalRange.heartDefault,
    this.breath = VitalRange.breathDefault,
    Map<int, RoomLayout> floorOverrides = const {},
    this.hubUrl,
  }) : floorOverrides = Map.unmodifiable({
         for (final floor in floorOverrides.entries)
           floor.key: Map<String, List<int>>.unmodifiable({
             for (final room in floor.value.entries)
               room.key: List<int>.unmodifiable(room.value),
           }),
       }) {
    if (hubUrl != null && !isValidHubUrl(hubUrl!)) {
      throw const FormatException('허브 주소는 http://호스트:포트 형식이어야 합니다.');
    }
    if (!heart.isValid || !breath.isValid) {
      throw const FormatException('심박과 호흡의 범위 경계를 확인해 주세요.');
    }
    for (final floor in this.floorOverrides.entries) {
      if (floor.key < 1 || floor.key > 9) {
        throw const FormatException('층 번호가 올바르지 않습니다.');
      }
      for (final room in floor.value.entries) {
        if (!room.key.startsWith(floor.key.toString()) ||
            room.key.contains(RegExp(r'[\\/:]')) ||
            room.value.any((n) => n <= 0) ||
            room.value.toSet().length != room.value.length) {
          throw const FormatException('호실 또는 침대 번호가 올바르지 않습니다.');
        }
      }
    }
  }

  final VitalRange heart;
  final VitalRange breath;

  /// Floors without an override follow the patient workbook.
  final Map<int, RoomLayout> floorOverrides;

  /// MedicalRadar hub for live values, e.g. http://127.0.0.1:8770. Null plays back CSV records.
  final String? hubUrl;

  static const defaultHubUrl = 'http://127.0.0.1:8770';

  static bool isValidHubUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'http' &&
        uri.host.isNotEmpty &&
        uri.path.replaceAll('/', '').isEmpty;
  }

  MonitorSettings copyWith({Map<int, RoomLayout>? floorOverrides}) =>
      MonitorSettings(
        heart: heart,
        breath: breath,
        floorOverrides: floorOverrides ?? this.floorOverrides,
        hubUrl: hubUrl,
      );

  Map<String, Object?> toJson() => {
    'version': 1,
    'heart': heart.boundaries,
    'breath': breath.boundaries,
    'floors': {
      for (final floor in floorOverrides.entries) '${floor.key}': floor.value,
    },
    if (hubUrl != null) 'hub': hubUrl,
  };

  factory MonitorSettings.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('지원하지 않는 전체 설정 형식입니다.');
    }
    return MonitorSettings(
      heart: VitalRange.fromJson(json['heart']),
      breath: VitalRange.fromJson(json['breath']),
      floorOverrides: {
        for (final floor in (json['floors'] as Map<String, dynamic>).entries)
          int.parse(floor.key): {
            for (final room in (floor.value as Map<String, dynamic>).entries)
              room.key: (room.value as List).cast<int>(),
          },
      },
      hubUrl: json['hub'] as String?,
    );
  }
}
