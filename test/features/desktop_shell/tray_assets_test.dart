import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/desktop_shell/data/tray_manager_port.dart';
import 'package:slipstream/features/desktop_shell/data/tray_view.dart';

void main() {
  test('every phase has an icon file that is a real .ico', () {
    for (final icon in TrayIcon.values) {
      final file = File(TrayManagerPort.assetOf(icon));
      expect(file.existsSync(), isTrue, reason: file.path);
      final bytes = file.readAsBytesSync();
      expect(bytes.sublist(0, 4), [0, 0, 1, 0], reason: file.path);
      // The tray asks for the small-icon size of the screen: 16 to 32 pixels
      // and in between, so there must be several.
      expect(bytes[4], greaterThanOrEqualTo(4), reason: file.path);
    }
  });

  test('the icons are in the bundle of the app', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/tray/'));
  });
}
