import 'dart:io';

class AppPaths {
  static final String _root = _findRoot();
  static String _findRoot() {
    final bundled = Directory(
      '${File(Platform.resolvedExecutable).parent.path}\\records',
    );
    if (bundled.existsSync()) return bundled.path;
    return r'C:\Users\User\Desktop\Radar Healthcare\monitoring program DV';
  }

  static String get patientInfoXlsx => '$_root\\patient info.xlsx';
  static String get dataDir => '$_root\\DATA';
}
