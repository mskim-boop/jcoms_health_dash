import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/bed.dart';
import '../services/hub_client.dart';
import '../state/dashboard_controller.dart';
import 'management_widgets.dart';
import 'record_page.dart';

enum _PatientField {
  name('환자명'),
  id('환자등록번호'),
  age('나이(만)'),
  gender('성별'),
  bloodType('혈액형'),
  disease('주요질환'),
  notes('특이사항');

  const _PatientField(this.label);

  final String label;
}

Future<void> showBedRegistrationDialog(BuildContext context, Bed bed) async {
  final controller = context.read<DashboardController>();
  final values = {
    _PatientField.name: bed.name,
    _PatientField.id: bed.patientId ?? '',
    _PatientField.age: bed.age,
    _PatientField.gender: bed.gender,
    _PatientField.bloodType: bed.bloodType,
    _PatientField.disease: bed.disease,
    _PatientField.notes: bed.notes,
  };

  final live = controller.isLive;
  final currentModule = controller.moduleSerial(bed.label) ?? '';
  var module = currentModule;
  final installed = controller.moduleInstallation(bed.label);
  final install = <_InstallField, String>{
    for (final field in _InstallField.values) field: field.read(installed),
  };
  final free = [
    for (final m in controller.modules)
      if (m.label == null) m.serial,
  ];

  String value(_PatientField field) {
    final text = values[field]!;
    return text.isEmpty ? '-' : text;
  }

  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => ManagementEditor(
      title: '${bed.label} · 호실 설정',
      fields: [
        if (!bed.isVacant)
          const Text(
            '환자명이나 등록번호를 변경하면 새 배정 시각부터 측정 기록을 표시합니다.',
            style: recordSecondaryStyle,
          ),
        for (final field in _PatientField.values)
          ManagementField(
            label: field.label,
            initial: values[field] == '-' ? '' : values[field]!,
            maxLength: field == _PatientField.age ? 3 : 120,
            lines: field == _PatientField.notes ? 2 : 1,
            validator: switch (field) {
              _PatientField.name =>
                (value) =>
                    value.isEmpty || value == '-' ? '환자명을 입력해 주세요.' : null,
              _PatientField.age =>
                (value) => value.isNotEmpty && (int.tryParse(value) ?? -1) < 0
                    ? '나이를 0 이상의 정수로 입력해 주세요.'
                    : null,
              _ => null,
            },
            onSaved: (value) => values[field] = value,
          ),
        if (live)
          ManagementField(
            label: '모듈 시리얼',
            initial: currentModule,
            maxLength: 13,
            validator: (value) =>
                value.isEmpty || HubClient.serialPattern.hasMatch(value)
                ? null
                : 'HRS-2026-0001 형식으로 입력해 주세요. 비우면 모듈 연결을 해제합니다.',
            onSaved: (value) => module = value,
          ),
        if (live)
          Text(
            free.isEmpty
                ? '배정되지 않은 모듈이 없습니다.'
                : '배정되지 않은 모듈: ${free.join(', ')}',
            style: recordSecondaryStyle,
          ),
        if (live)
          Text(
            installed?.installedAt == null
                ? '설치 정보 (값을 바꾸면 새 설치 기록으로 저장됩니다)'
                : '설치 정보 · ${installed!.installedAt} 설치 '
                      '(값을 바꾸면 새 설치 기록으로 저장됩니다)',
            style: recordSecondaryStyle,
          ),
        if (live)
          for (final field in _InstallField.values)
            ManagementField(
              label: field.label,
              initial: install[field]!,
              maxLength: field.maxLength,
              lines: field == _InstallField.note ? 2 : 1,
              validator: field.validate,
              onSaved: (value) => install[field] = value.trim(),
            ),
      ],
      save: () async {
        await controller.saveAssignment(
          Bed(
            room: bed.room,
            bedNo: bed.bedNo,
            name: value(_PatientField.name),
            patientId: value(_PatientField.id) == '-'
                ? null
                : value(_PatientField.id),
            age: value(_PatientField.age),
            gender: value(_PatientField.gender),
            bloodType: value(_PatientField.bloodType),
            disease: value(_PatientField.disease),
            notes: value(_PatientField.notes),
          ),
        );
        if (live) {
          await controller.assignModule(
            bed,
            module,
            _InstallField.build(install),
          );
        }
      },
      clearAssignment: bed.isVacant
          ? null
          : () => controller.saveAssignment(Bed.empty(bed.room, bed.bedNo)),
    ),
  );
  if (context.mounted && saved == true) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('환자 정보를 저장했습니다.')));
  }
}

/// Installation values asked in the dialog (hub `POST /api/install`).
enum _InstallField {
  height('설치 높이 (cm)', 6, 0, 1000),
  tilt('기울기 (°, 아래쪽 -)', 6, -90, 90),
  distance('침대와 거리 (cm)', 6, 0, 2000),
  mount('설치 방식 (벽 / 천장 / 스탠드 / 기타)', 4),
  position('설치 위치', 120),
  installer('설치자', 40),
  note('설치 메모', 200);

  const _InstallField(this.label, this.maxLength, [this.low, this.high]);

  final String label;
  final int maxLength;
  final double? low;
  final double? high;

  bool get isNumber => low != null;

  static String _text(double? v) => v == null
      ? ''
      : v == v.roundToDouble()
      ? v.toInt().toString()
      : v.toString();

  String read(ModuleInstallation? i) => switch (this) {
    height => _text(i?.heightCm),
    tilt => _text(i?.tiltDeg),
    distance => _text(i?.distanceCm),
    mount => ModuleInstallation.mounts[i?.mount] ?? '',
    position => i?.position ?? '',
    installer => i?.installer ?? '',
    note => i?.note ?? '',
  };

  String? validate(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    if (isNumber) {
      final n = double.tryParse(value);
      return n == null || n < low! || n > high!
          ? '${_text(low)} ~ ${_text(high)} 사이 숫자로 입력해 주세요.'
          : null;
    }
    if (this == mount && !ModuleInstallation.mounts.containsValue(value)) {
      return '벽, 천장, 스탠드, 기타 중 하나로 입력해 주세요.';
    }
    return null;
  }

  static ModuleInstallation build(Map<_InstallField, String> v) {
    double? number(_InstallField f) =>
        v[f]!.isEmpty ? null : double.parse(v[f]!);
    String? text(_InstallField f) => v[f]!.isEmpty ? null : v[f];
    final mount = v[_InstallField.mount]!;
    return ModuleInstallation(
      heightCm: number(height),
      tiltDeg: number(tilt),
      distanceCm: number(distance),
      mount: ModuleInstallation.mounts.entries
          .where((e) => e.value == mount)
          .map((e) => e.key)
          .firstOrNull,
      position: text(position),
      installer: text(installer),
      note: text(note),
    );
  }
}
