import '../services/hub_access.dart';
import 'vital_level.dart';
import 'heart_correction.dart';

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

/// A saved ceiling installation and bed placement, reusable for any bed.
/// [zone] holds the bed zone in metres (keys: [zoneKeys]); [heightCm] is the
/// ceiling height of the radar.
class LayoutPreset {
  LayoutPreset({
    required String name,
    required this.heightCm,
    required Map<String, double> zone,
  }) : name = name.trim(),
       zone = Map.unmodifiable({for (final k in zoneKeys) k: zone[k]!}) {
    if (this.name.isEmpty || this.name.length > maxName) {
      throw const FormatException('프리셋 이름을 1~30자로 입력해 주세요.');
    }
    if (!heightCm.isFinite || heightCm <= 0 || heightCm > 1000) {
      throw const FormatException('프리셋의 설치 높이가 올바르지 않습니다.');
    }
    final z = this.zone;
    if (z.values.any((v) => !v.isFinite) ||
        z['left']! >= z['right']! ||
        z['front']! >= z['back']! ||
        z['margin']! < 0 ||
        z['bed_height']! < 0) {
      throw const FormatException('프리셋의 침대 배치가 올바르지 않습니다.');
    }
  }

  static const zoneKeys = [
    'left',
    'right',
    'front',
    'back',
    'margin',
    'bed_height',
  ];
  static const maxName = 30;

  final String name;
  final double heightCm;
  final Map<String, double> zone;

  /// Geometry for /api/learn: the zone plus the radar height in metres.
  Map<String, double> get geometry => {...zone, 'height': heightCm / 100};

  Map<String, Object?> toJson() => {
    'name': name,
    'heightCm': heightCm,
    'zone': zone,
  };

  factory LayoutPreset.fromJson(Map<String, dynamic> data) {
    final zone = data['zone'];
    if (zone is! Map || !zoneKeys.every((k) => zone[k] is num)) {
      throw const FormatException('프리셋 형식이 올바르지 않습니다.');
    }
    return LayoutPreset(
      name: data['name'] as String,
      heightCm: (data['heightCm'] as num).toDouble(),
      zone: {for (final k in zoneKeys) k: (zone[k] as num).toDouble()},
    );
  }
}

class MonitorSettings {
  MonitorSettings({
    this.heart = VitalRange.heartDefault,
    this.heartCorrection = HeartCorrection.raw,
    this.breath = VitalRange.breathDefault,
    Map<int, RoomLayout> floorOverrides = const {},
    this.hubUrl,
    String? hubAccessCode,
    String hospitalName = defaultHospitalName,
    List<LayoutPreset> layoutPresets = const [],
    this.autoUpdate = true,
    this.fullscreen = false,
  }) : hubAccessCode = (hubAccessCode?.trim().isEmpty ?? true)
           ? null
           : hubAccessCode!.trim(),
       hospitalName = hospitalName.trim(),
       layoutPresets = List.unmodifiable(layoutPresets),
       floorOverrides = Map.unmodifiable({
         for (final floor in floorOverrides.entries)
           floor.key: Map<String, List<int>>.unmodifiable({
             for (final room in floor.value.entries)
               room.key: List<int>.unmodifiable(room.value),
           }),
       }) {
    if (hubUrl != null && !isValidHubUrl(hubUrl!)) {
      throw const FormatException(
        '허브 주소는 http://호스트:포트 또는 https://호스트:포트 형식이어야 합니다.',
      );
    }
    if (hubUrl != null &&
        hubUrl!.startsWith('https://') &&
        !HubAccess.isValidCode(this.hubAccessCode ?? '')) {
      throw const FormatException(
        '다른 PC의 허브(https://)에는 허브 PC의 허브 접속 코드가 필요합니다.',
      );
    }
    if (this.hospitalName.isEmpty ||
        this.hospitalName.length > maxHospitalName) {
      throw const FormatException('병원 이름을 1~30자로 입력해 주세요.');
    }
    if (this.layoutPresets.length > maxPresets ||
        this.layoutPresets.map((p) => p.name).toSet().length !=
            this.layoutPresets.length) {
      throw const FormatException('프리셋 이름이 겹치거나 너무 많습니다.');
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
  final HeartCorrection heartCorrection;
  final VitalRange breath;

  /// Floors without an override follow the patient workbook.
  final Map<int, RoomLayout> floorOverrides;

  /// MedicalRadar hub for live values, e.g. http://127.0.0.1:8770. Null plays back CSV records.
  final String? hubUrl;

  static const defaultHubUrl = 'http://127.0.0.1:8770';

  /// `<token>.<certificate fingerprint>` of a hub on another PC (https://);
  /// see [HubAccess]. Null for the hub on this PC.
  final String? hubAccessCode;

  /// Name shown in the dashboard header.
  final String hospitalName;

  static const defaultHospitalName = '바른요양병원';
  static const maxHospitalName = 30;

  /// Saved ceiling installation + bed placement presets, by unique name.
  final List<LayoutPreset> layoutPresets;

  static const maxPresets = 50;

  /// Install a new dashboard build by itself: once no alert is open, after
  /// a 60 s countdown that staff can postpone. Off: only the update button.
  final bool autoUpdate;

  /// Keep the dashboard's window mode on this PC across restarts.
  final bool fullscreen;

  static bool isValidHubUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.path.replaceAll('/', '').isEmpty;
  }

  MonitorSettings copyWith({
    Map<int, RoomLayout>? floorOverrides,
    List<LayoutPreset>? layoutPresets,
    bool? fullscreen,
    HeartCorrection? heartCorrection,
  }) => MonitorSettings(
    heart: heart,
    heartCorrection: heartCorrection ?? this.heartCorrection,
    breath: breath,
    floorOverrides: floorOverrides ?? this.floorOverrides,
    hubUrl: hubUrl,
    hubAccessCode: hubAccessCode,
    hospitalName: hospitalName,
    layoutPresets: layoutPresets ?? this.layoutPresets,
    autoUpdate: autoUpdate,
    fullscreen: fullscreen ?? this.fullscreen,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'heart': heart.boundaries,
    'heartCorrection': heartCorrection.name,
    'breath': breath.boundaries,
    'floors': {
      for (final floor in floorOverrides.entries) '${floor.key}': floor.value,
    },
    if (hubUrl != null) 'hub': hubUrl,
    if (hubAccessCode != null) 'hubCode': hubAccessCode,
    'hospital': hospitalName,
    if (layoutPresets.isNotEmpty)
      'presets': [for (final p in layoutPresets) p.toJson()],
    if (!autoUpdate) 'autoUpdate': false,
    if (fullscreen) 'fullscreen': true,
  };

  factory MonitorSettings.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('지원하지 않는 전체 설정 형식입니다.');
    }
    return MonitorSettings(
      heart: VitalRange.fromJson(json['heart']),
      heartCorrection:
          json['heartCorrection'] == HeartCorrection.quarterSwing.name
          ? HeartCorrection.quarterSwing
          : HeartCorrection.raw,
      breath: VitalRange.fromJson(json['breath']),
      floorOverrides: {
        for (final floor in (json['floors'] as Map<String, dynamic>).entries)
          int.parse(floor.key): {
            for (final room in (floor.value as Map<String, dynamic>).entries)
              room.key: (room.value as List).cast<int>(),
          },
      },
      hubUrl: json['hub'] as String?,
      hubAccessCode: json['hubCode'] as String?,
      hospitalName: json['hospital'] as String? ?? defaultHospitalName,
      layoutPresets: [
        for (final p in (json['presets'] as List<dynamic>? ?? const []))
          LayoutPreset.fromJson(p as Map<String, dynamic>),
      ],
      autoUpdate: json['autoUpdate'] as bool? ?? true,
      fullscreen: json['fullscreen'] as bool? ?? false,
    );
  }
}
