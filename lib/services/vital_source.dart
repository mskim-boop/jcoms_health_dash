import '../models/vital_row.dart';

/// Where bed measurements come from: recorded CSV playback or the live hub.
abstract class VitalSource {
  /// True when values come from the MedicalRadar hub in real time.
  bool get isLive;

  /// Last connection problem, or null while data arrives normally.
  String? get error;

  Future<void> preload(
    Iterable<String> room,
    Map<String, List<int>> roomBedNos,
  );

  /// Rows recorded for a bed (oldest first), used by statistics and alerts.
  List<VitalRow> rowsOf(String bedLabel);

  /// The value to show now. Playback uses [cursor]; live ignores it.
  VitalRow? current(String bedLabel, int cursor);

  /// Longest playback length (0 for live sources).
  int get maxRowCount;

  /// Fetch new live values. Playback does nothing.
  Future<void> refresh();

  void close() {}
}
