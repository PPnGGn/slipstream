import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/desktop_shell/data/window_manager_port.dart';

// Quit crashed the app every time (flutter_windows.dll, read of address 0x10,
// on Flutter 3.50.2 and 3.44.8 alike) while it tore the window down through
// the plugin's `destroy`. The process is ended instead, which is clean
// (docs/windows.md, "Падение при «Выйти»"). These tests keep the teardown from
// coming back; they cannot reproduce the crash itself.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('window_manager');
  late List<String> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('exit ends the process, with success', () async {
    final ended = <int>[];
    await WindowManagerPort(endProcess: ended.add).exit();
    expect(ended, [0]);
  });

  test('exit does not tear the window down through the plugin', () async {
    await WindowManagerPort(endProcess: (_) {}).exit();
    expect(calls, isNot(contains('destroy')));
    expect(calls, isNot(contains('close')));
  });

  test('hiding the window still goes through the plugin', () async {
    await WindowManagerPort(endProcess: (_) {}).hide();
    expect(calls, ['hide']);
  });
}
