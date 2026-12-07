@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/core/platform/windows/advapi32.dart';
import 'package:slipstream/features/vpn/data/windows/registry_internet_settings.dart';

// The real registry, but a key of its own under HKCU: the proxy settings of
// the person running the tests are not touched.
void main() {
  final path = r'Software\SlipstreamTest\Proxy' '$pid';
  late RegistryInternetSettings settings;

  setUp(() => settings = RegistryInternetSettings(keyPath: path));

  tearDownAll(() {
    RegistryKey.deleteKey(RegistryKey.hkcu, path);
    RegistryKey.deleteKey(RegistryKey.hkcu, r'Software\SlipstreamTest');
  });

  test('a key that does not exist has no values', () {
    expect(settings.read(['ProxyEnable', 'ProxyServer']), isEmpty);
  });

  test('writes and reads back numbers and text', () {
    settings.write({
      'ProxyEnable': 1,
      'ProxyServer': '127.0.0.1:4242',
      'ProxyOverride': 'localhost;127.*;<local>',
    });
    expect(settings.read(['ProxyEnable', 'ProxyServer', 'ProxyOverride']), {
      'ProxyEnable': 1,
      'ProxyServer': '127.0.0.1:4242',
      'ProxyOverride': 'localhost;127.*;<local>',
    });
  });

  test('a value that was not asked for is not returned', () {
    settings.write({'ProxyEnable': 0, 'ProxyServer': 'x:1'});
    expect(settings.read(['ProxyServer']), {'ProxyServer': 'x:1'});
  });

  test('null deletes a value, and deleting what is not there is fine', () {
    settings.write({'ProxyServer': 'x:1', 'AutoConfigURL': 'http://pac'});
    settings.write({'AutoConfigURL': null, 'NeverExisted': null});
    expect(settings.read(['ProxyServer', 'AutoConfigURL']), {
      'ProxyServer': 'x:1',
    });
  });

  test('overwrites a value, and keeps text that is not ASCII', () {
    settings.write({'ProxyServer': 'one:1'});
    settings.write({'ProxyServer': 'прокси.пример:8080'});
    expect(settings.read(['ProxyServer']), {
      'ProxyServer': 'прокси.пример:8080',
    });
  });

  test('text longer than a short buffer comes back whole', () {
    final long = List.generate(300, (i) => '10.$i.*').join(';');
    settings.write({'ProxyOverride': long});
    expect(settings.read(['ProxyOverride'])['ProxyOverride'], long);
  });

  test('an empty string is a value, not an absent one', () {
    settings.write({'ProxyOverride': ''});
    expect(settings.read(['ProxyOverride']), {'ProxyOverride': ''});
  });

  group('the restore at the next logon', () {
    // A key of the test's own: nothing is run at the next logon.
    late RunOnceLogonRestore logon;
    late RegistryInternetSettings entries;

    setUp(() {
      logon = RunOnceLogonRestore(r'C:\x y\slipstream.exe', keyPath: path);
      entries = RegistryInternetSettings(keyPath: path);
    });

    test('writes the command and takes it away again', () {
      logon.arm();
      expect(entries.read(['SlipstreamRestoreProxy']), {
        'SlipstreamRestoreProxy': r'"C:\x y\slipstream.exe" --restore-proxy',
      });

      logon.disarm();
      expect(entries.read(['SlipstreamRestoreProxy']), isEmpty);
    });

    test('calling off what was never asked for is fine', () {
      logon.disarm();
    });
  });

  group('MachineGuid', () {
    test('the machine has one, in the usual form', () {
      final guid = readMachineGuid();
      expect(guid, isNotNull);
      expect(
        guid,
        matches(RegExp(r'^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')),
      );
    });
  });

  test('the real Internet Settings key can be opened for reading', () {
    // Only reads: proves the default path is right, changes nothing.
    final real = RegistryInternetSettings();
    final values = real.read(['ProxyEnable', 'ProxyServer']);
    expect(values.keys, everyElement(isIn(['ProxyEnable', 'ProxyServer'])));
    expect(Platform.isWindows, isTrue);
  });
}
