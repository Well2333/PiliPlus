import 'dart:io';

import 'package:PiliPlus/utils/desktop_profile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

void main() {
  test('an unset profile keeps the standard data location', () {
    expect(DesktopProfile.resolve(null), isNull);
    expect(DesktopProfile.resolve(''), isNull);
  });
  test('a relative profile cannot redirect data unexpectedly', () {
    expect(
      () => DesktopProfile.resolve('relative/profile'),
      throwsFormatException,
    );
  });
  test('an absolute profile is normalized', () {
    final root = path.join(Directory.systemTemp.path, 'profile-fixture');
    expect(DesktopProfile.resolve(path.join(root, 'child', '..')), root);
  });
}
