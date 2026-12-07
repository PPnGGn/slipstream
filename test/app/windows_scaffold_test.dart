import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Guards the hand-edited parts of the generated Windows runner: a repeated
// `flutter create` would bring the template defaults back (name `slipstream`
// in the window title, `com.example` in the file properties, the Flutter icon).
void main() {
  String read(String path) => File(path).readAsStringSync();

  test('the exe is called slipstream', () {
    expect(
      read('windows/CMakeLists.txt'),
      contains('set(BINARY_NAME "slipstream")'),
    );
  });

  group('Runner.rc (file properties of the exe)', () {
    late String rc;
    setUp(() => rc = read('windows/runner/Runner.rc'));

    test('names the product and the description', () {
      expect(rc, contains('VALUE "ProductName", "Slipstream"'));
      expect(rc, contains('VALUE "FileDescription", "Slipstream VPN"'));
      expect(rc, contains('VALUE "CompanyName", "Slipstream"'));
    });

    test('keeps no template leftovers', () {
      expect(rc, isNot(contains('com.example')));
      expect(rc, isNot(contains('com.slipstream')));
      expect(rc, isNot(contains('A new Flutter project')));
    });
  });

  test('the window title is Slipstream VPN', () {
    expect(
      read('windows/runner/main.cpp'),
      contains('window.Create(L"Slipstream VPN"'),
    );
  });

  test('the icon is a multi-size .ico, not the Flutter default', () {
    final bytes = File('windows/runner/resources/app_icon.ico').readAsBytesSync();
    // ICONDIR: reserved = 0, type = 1 (icon), then the image count.
    expect(bytes.sublist(0, 4), [0, 0, 1, 0]);
    final count = bytes[4] | (bytes[5] << 8);
    expect(count, greaterThanOrEqualTo(4));
  });

  test('uninstall puts the system proxy back, after the service is gone', () {
    // While the service lives it may hold a System Proxy session, and the
    // restore leaves a running session its proxy.
    final iss = read('windows/installer/slipstream.iss');
    final uninstall = iss.substring(
      iss.indexOf('procedure CurUninstallStepChanged'),
    );
    expect(uninstall, contains('RestoreProxy();'));
    expect(
      uninstall.indexOf('RestoreProxy();'),
      greaterThan(uninstall.indexOf('RemoveService();')),
    );
    expect(iss, contains("'--restore-proxy'"));
  });

  test('the restore run ends before the window and its single instance', () {
    final main = read('lib/main.dart');
    expect(main, contains('args.contains(restoreProxyFlag)'));
    expect(
      main.indexOf('args.contains(restoreProxyFlag)'),
      lessThan(main.indexOf('!_isFirstWindowsInstance()')),
    );
  });

  test('the window never asks for administrator rights', () {
    // Only the service runs elevated; the window stays an ordinary user's.
    final manifest = read('windows/runner/runner.exe.manifest');
    expect(manifest, isNot(contains('requireAdministrator')));
    expect(manifest, isNot(contains('highestAvailable')));
  });
}
