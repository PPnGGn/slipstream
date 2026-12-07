@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/windows/windows_guard.dart';

// The script that runs `slipstream-service.exe release`, run for real but
// without the elevation (no UAC prompt) and against stand-ins for the service.
void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('slip guard\'s '));
  tearDown(() => dir.deleteSync(recursive: true));

  /// A program that ends with [code].
  String exitingWith(int code) {
    final file = File('${dir.path}\\service.cmd')
      ..writeAsStringSync('@exit /b $code\r\n');
    return file.path;
  }

  Future<int> run(String exe) async => (await Process.run(
    'powershell.exe',
    ['-NoProfile', '-Command', releaseScript(exe, elevate: false)],
  )).exitCode;

  test('a release that worked is a success', () async {
    expect(await run(exitingWith(0)), 0);
  });

  test('the failure of release comes through', () async {
    expect(await run(exitingWith(1)), 1);
  });

  test('a program that cannot be started is a failure', () async {
    // The same path a cancelled UAC prompt takes: Start-Process throws.
    expect(await run('${dir.path}\\missing.exe'), isNot(0));
  });

  test('the real run asks for the administrator', () {
    expect(releaseScript(r'C:\x\service.exe'), contains('-Verb RunAs'));
    expect(
      releaseScript(r'C:\x\service.exe', elevate: false),
      isNot(contains('RunAs')),
    );
  });
}
