import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/client_identity/data/hwid.dart';
import 'package:slipstream/features/client_identity/data/windows_device_info.dart';

void main() {
  group('windowsVersionOf', () {
    test('reads the number out of the text of dart:io', () {
      expect(
        windowsVersionOf('"Windows 10 Pro" 10.0 (Build 26300)'),
        '10.0.26300',
      );
    });

    test('keeps the text when there is no number to find', () {
      expect(windowsVersionOf('something else'), 'something else');
    });
  });

  group('WindowsDeviceInfo', () {
    test('the id of the installation is the device id', () async {
      final info = await WindowsDeviceInfo(
        machineGuid: () => '1b4e28ba-2fa1-11d2-883f-b9a761bde3fb',
        osVersion: () => '"Windows 10 Pro" 10.0 (Build 26300)',
      ).getDeviceInfo();

      expect(info.deviceId, '1b4e28ba-2fa1-11d2-883f-b9a761bde3fb');
      expect(info.os, 'Windows');
      expect(info.osVersion, '10.0.26300');
      expect(info.model, 'PC');
    });

    test('the HWID that comes out is valid for the panels', () async {
      final info = await WindowsDeviceInfo(
        machineGuid: () => '1b4e28ba-2fa1-11d2-883f-b9a761bde3fb',
        osVersion: () => '10.0',
      ).getDeviceInfo();
      expect(isValidHwid(hwidFromDeviceId(info.deviceId!)), isTrue);
    });

    test('without a machine id the device has none (a random HWID is kept)', () async {
      final info = await WindowsDeviceInfo(
        machineGuid: () => null,
        osVersion: () => '10.0',
      ).getDeviceInfo();
      expect(info.deviceId, isNull);
    });

    test('a registry that cannot be read is no id, not a failure', () async {
      final info = await WindowsDeviceInfo(
        machineGuid: () => throw StateError('no access'),
        osVersion: () => '10.0',
      ).getDeviceInfo();
      expect(info.deviceId, isNull);
    });
  });
}
