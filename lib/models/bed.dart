/// patient info.xlsx 한 행(=하나의 베드)에 대한 환자 정보.
class Bed {
  final String room; // 시트명이자 호실번호, 예: "201"
  final int bedNo; // 베드번호, 예: 1
  final String name; // 환자가 없으면 '-'
  final String? patientId; // K열: 환자등록번호
  final String age; // 나이(만)
  final String gender; // 성별
  final String bloodType; // 혈액형
  final String disease; // 주요질환
  final String notes; // 특이사항
  final DateTime? measurementsSince;

  Bed({
    required this.room,
    required this.bedNo,
    required this.name,
    this.patientId,
    required this.age,
    required this.gender,
    required this.bloodType,
    required this.disease,
    required this.notes,
    this.measurementsSince,
  });

  factory Bed.fromJson(Map<String, dynamic> data) => Bed(
    room: data['room'] as String,
    bedNo: data['bedNo'] as int,
    name: data['name'] as String,
    patientId: data['patientId'] as String?,
    age: data['age'] as String,
    gender: data['gender'] as String,
    bloodType: data['bloodType'] as String,
    disease: data['disease'] as String,
    notes: data['notes'] as String,
    measurementsSince: DateTime.tryParse(
      data['measurementsSince'] as String? ?? '',
    ),
  );

  Map<String, Object?> toJson() => {
    'room': room,
    'bedNo': bedNo,
    'name': name,
    'patientId': patientId,
    'age': age,
    'gender': gender,
    'bloodType': bloodType,
    'disease': disease,
    'notes': notes,
    'measurementsSince': measurementsSince?.toIso8601String(),
  };

  Bed withMeasurementStart(DateTime? since) => Bed(
    room: room,
    bedNo: bedNo,
    name: name,
    patientId: patientId,
    age: age,
    gender: gender,
    bloodType: bloodType,
    disease: disease,
    notes: notes,
    measurementsSince: since,
  );

  factory Bed.empty(String room, int bedNo) => Bed(
    room: room,
    bedNo: bedNo,
    name: '-',
    age: '-',
    gender: '-',
    bloodType: '-',
    disease: '-',
    notes: '-',
  );

  /// 호실 표기: '호실'-'베드번호' (예: 202-6)
  String get label => '$room-$bedNo';

  /// 층수: 호실 번호의 첫 자리 (예: 201 -> 2층)
  int get floor => int.parse(room.substring(0, 1));

  /// 환자가 등록되어 있지 않은 베드인지 여부 (이름이 '-')
  bool get isVacant => name.trim() == '-' || name.trim().isEmpty;
}
