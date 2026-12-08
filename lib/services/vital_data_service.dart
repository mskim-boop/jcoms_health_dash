import 'dart:io';

import 'package:csv/csv.dart';

import '../config/paths.dart';
import '../models/vital_row.dart';
import 'vital_source.dart';

/// 'DATA/{호실}/{호실}-{베드번호}_*.csv' 측정데이터 파일을 읽어 캐싱한다.
/// 데이터는 2행부터 순차로 읽고, 마지막 행 이후에는 다시 2행부터 순환 읽기 한다.
class VitalDataService implements VitalSource {
  @override
  bool get isLive => false;

  @override
  String? get error => null;

  @override
  VitalRow? current(String bedLabel, int cursor) => at(bedLabel, cursor);

  @override
  Future<void> refresh() async {}

  @override
  void close() {}

  final Map<String, List<VitalRow>> _cache = {};

  /// 등록된 모든 베드의 CSV를 미리 읽어 메모리에 캐싱한다.
  @override
  Future<void> preload(
    Iterable<String> room,
    Map<String, List<int>> roomBedNos,
  ) async {
    for (final r in room) {
      final bedNos = roomBedNos[r] ?? const [];
      for (final bedNo in bedNos) {
        await _load('$r-$bedNo', r);
      }
    }
  }

  Future<List<VitalRow>> _load(String bedLabel, String room) async {
    if (_cache.containsKey(bedLabel)) return _cache[bedLabel]!;

    final dir = Directory('${AppPaths.dataDir}\\$room');
    List<VitalRow> rows = const [];
    if (await dir.exists()) {
      final match = await dir
          .list()
          .where(
            (e) =>
                e is File && e.uri.pathSegments.last.startsWith('${bedLabel}_'),
          )
          .cast<File>()
          .toList();
      if (match.isNotEmpty) {
        rows = await _parseCsv(match.first);
      }
    }
    _cache[bedLabel] = rows;
    return rows;
  }

  Future<List<VitalRow>> _parseCsv(File file) async {
    try {
      var content = await file.readAsString();
      if (content.isNotEmpty && content.codeUnitAt(0) == 0xFEFF) {
        content = content.substring(1);
      }
      final table = const CsvToListConverter(
        eol: '\n',
        shouldParseNumbers: false,
      ).convert(content);
      if (table.isEmpty) return const [];

      final rows = <VitalRow>[];
      for (final row in table.skip(1)) {
        if (row.length < 13) continue;
        final fall = double.tryParse(row[7].toString());
        final resp = double.tryParse(row[10].toString());
        final heart = double.tryParse(row[12].toString());
        if (fall == null || resp == null || heart == null) continue;
        if (fall.isNaN ||
            resp.isNaN ||
            heart.isNaN ||
            fall.isInfinite ||
            resp.isInfinite ||
            heart.isInfinite) {
          continue;
        }
        rows.add(
          VitalRow(
            recordedAt: DateTime.tryParse(row[0].toString().trim()),
            fall: fall,
            resp: resp,
            heart: heart,
          ),
        );
      }
      return rows;
    } catch (_) {
      return const [];
    }
  }

  /// 베드의 캐시된 측정 데이터 전체 (없으면 빈 리스트).
  @override
  List<VitalRow> rowsOf(String bedLabel) => _cache[bedLabel] ?? const [];

  /// 전역 tick 커서에 해당하는 값. 데이터가 없으면 null.
  VitalRow? at(String bedLabel, int cursor) {
    final rows = rowsOf(bedLabel);
    if (rows.isEmpty) return null;
    return rows[cursor % rows.length];
  }

  /// 캐시된 베드 중 가장 긴 데이터 길이 (전역 커서 순환 기준).
  @override
  int get maxRowCount {
    var max = 0;
    for (final rows in _cache.values) {
      if (rows.length > max) max = rows.length;
    }
    return max;
  }
}
