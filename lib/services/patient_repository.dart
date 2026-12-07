import 'dart:io';

import 'package:excel/excel.dart';

import '../config/paths.dart';
import '../models/bed.dart';

/// 'patient info.xlsx' 파일을 읽어 호실(시트)별 베드/환자 정보를 만든다.
/// 호실(병실)은 시트 이름으로 구분되어 있다.
class PatientRepository {
  /// room(호실번호) -> 베드번호 순으로 정렬된 Bed 목록
  Future<Map<String, List<Bed>>> loadRooms() async {
    final file = File(AppPaths.patientInfoXlsx);
    final bytes = await file.readAsBytes();
    final workbook = Excel.decodeBytes(bytes);

    final rooms = <String, List<Bed>>{};

    for (final sheetName in workbook.tables.keys) {
      final sheet = workbook.tables[sheetName];
      if (sheet == null) continue;

      final beds = <Bed>[];
      for (final row in sheet.rows.skip(1)) {
        if (row.isEmpty) continue;
        final bedNoText = _cellText(row.isNotEmpty ? row[0] : null);
        final bedNo = int.tryParse(bedNoText);
        if (bedNo == null) continue;

        final patientId = _cellText(row.length > 10 ? row[10] : null).trim();
        beds.add(
          Bed(
            room: sheetName,
            bedNo: bedNo,
            patientId: patientId.isEmpty || patientId == '-' ? null : patientId,
            name: _cellText(row.length > 1 ? row[1] : null, fallback: '-'),
            age: _cellText(row.length > 2 ? row[2] : null, fallback: '-'),
            gender: _cellText(row.length > 3 ? row[3] : null, fallback: '-'),
            bloodType: _cellText(row.length > 5 ? row[5] : null, fallback: '-'),
            disease: _cellText(row.length > 6 ? row[6] : null, fallback: '-'),
            notes: _cellText(row.length > 11 ? row[11] : null, fallback: '-'),
          ),
        );
      }

      beds.sort((a, b) => a.bedNo.compareTo(b.bedNo));
      if (beds.isNotEmpty) {
        rooms[sheetName] = beds;
      }
    }

    return rooms;
  }

  String _cellText(Data? cell, {String fallback = ''}) {
    final value = cell?.value;
    if (value == null) return fallback;
    if (value is TextCellValue) return value.value.text ?? fallback;
    if (value is IntCellValue) return value.value.toString();
    if (value is DoubleCellValue) {
      final v = value.value;
      if (v == v.roundToDouble()) return v.toInt().toString();
      return v.toString();
    }
    return value.toString();
  }
}
