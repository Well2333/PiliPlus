import 'dart:io';

import 'package:path/path.dart' as path;

abstract final class DesktopProfile {
  static String? get root =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS
      ? resolve(Platform.environment['PILIPLUS_DATA_DIR'])
      : null;

  static String? resolve(String? value) {
    if (value == null || value.isEmpty) return null;
    if (!path.isAbsolute(value)) {
      throw const FormatException('PILIPLUS_DATA_DIR must be an absolute path');
    }
    return path.normalize(value);
  }
}
