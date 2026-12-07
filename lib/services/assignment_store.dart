import 'dart:convert';
import 'dart:io';

import '../models/bed.dart';
import '../models/monitor_settings.dart';

class AssignmentStore {
  AssignmentStore({Directory? directory})
    : _directory =
          directory ??
          Directory(
            '${Platform.environment['LOCALAPPDATA'] ?? Platform.environment['USERPROFILE'] ?? Directory.current.path}'
            '${Platform.pathSeparator}Incare24V2',
          );

  final Directory _directory;

  Future<Map<String, Bed>> load() async {
    final rows = await _read('bed-assignments.json');
    final assignments = rows.map(Bed.fromJson);
    return {for (final bed in assignments) bed.label: bed};
  }

  Future<void> save(Iterable<Bed> beds) =>
      _write('bed-assignments.json', beds.map((bed) => bed.toJson()).toList());

  Future<MonitorSettings?> loadSettings() async {
    final file = _file('monitor-settings.json');
    if (!await file.exists()) return null;
    return MonitorSettings.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
  }

  Future<void> saveSettings(MonitorSettings settings) =>
      _write('monitor-settings.json', settings.toJson());

  Future<List<Map<String, dynamic>>> loadAlertEntries() async {
    final file = _file('alert-journal.jsonl');
    if (!await file.exists()) return [];
    return (await file.readAsLines())
        .where((s) => s.trim().isNotEmpty)
        .map((s) => jsonDecode(s) as Map<String, dynamic>)
        .toList();
  }

  Future<void> appendAlertEntries(List<Map<String, dynamic>> entries) async {
    await _directory.create(recursive: true);
    await _file('alert-journal.jsonl').writeAsString(
      '${entries.map(jsonEncode).join('\n')}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  File _file(String name) =>
      File('${_directory.path}${Platform.pathSeparator}$name');

  Future<List<Map<String, dynamic>>> _read(String name) async {
    final file = _file(name);
    if (!await file.exists()) return [];
    final json = jsonDecode(await file.readAsString()) as List<dynamic>;
    return json.cast<Map<String, dynamic>>();
  }

  Future<void> _write(String name, Object data) async {
    await _directory.create(recursive: true);
    final tempDirectory = await _directory.createTemp('.write-');
    final tempFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}$name',
    );
    try {
      await tempFile.writeAsString(jsonEncode(data), flush: true);
      await tempFile.rename(_file(name).path);
    } finally {
      try {
        if (await tempFile.exists()) await tempFile.delete();
        await tempDirectory.delete();
      } on FileSystemException {
        // 파일 저장이 끝난 뒤 임시 파일 정리만 실패한 경우 저장 결과는 유지한다.
      }
    }
  }
}
