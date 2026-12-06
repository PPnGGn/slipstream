import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slipstream/features/connection_mode/cubit/connection_mode_cubit.dart';
import 'package:slipstream/features/connection_mode/data/connection_mode_store.dart';
import 'package:slipstream/features/connection_mode/data/connection_mode_support.dart';
import 'package:slipstream/features/connection_mode/data/cubit_launch_settings.dart';
import 'package:slipstream/features/routing/cubit/lan_bypass_cubit.dart';
import 'package:slipstream/features/routing/data/lan_bypass_store.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SharedPreferences> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  group('isConnectionModeSupported', () {
    test('only Windows has a choice of how to carry the traffic', () {
      expect(isConnectionModeSupported(TargetPlatform.windows), isTrue);
      expect(isConnectionModeSupported(TargetPlatform.android), isFalse);
      expect(isConnectionModeSupported(TargetPlatform.iOS), isFalse);
      expect(isConnectionModeSupported(TargetPlatform.macOS), isFalse);
      expect(isConnectionModeSupported(TargetPlatform.linux), isFalse);
    });
  });

  group('ConnectionModeStore', () {
    test('a fresh install uses the tunnel', () async {
      final store = ConnectionModeStore(await prefsWith({}));
      expect(store.load(), WindowsConnectionMode.tun);
    });

    test('keeps what was saved', () async {
      final prefs = await prefsWith({});
      await ConnectionModeStore(prefs).save(WindowsConnectionMode.systemProxy);
      expect(
        ConnectionModeStore(prefs).load(),
        WindowsConnectionMode.systemProxy,
      );
    });

    test('a value it does not know is the tunnel', () async {
      final store = ConnectionModeStore(
        await prefsWith({'windows_connection_mode': 'something_new'}),
      );
      expect(store.load(), WindowsConnectionMode.tun);
    });
  });

  group('ConnectionModeCubit', () {
    test('starts from the store', () async {
      final cubit = ConnectionModeCubit(
        store: ConnectionModeStore(
          await prefsWith({'windows_connection_mode': 'system_proxy'}),
        ),
      );
      expect(cubit.state, WindowsConnectionMode.systemProxy);
    });

    test('setMode emits and stores', () async {
      final store = ConnectionModeStore(await prefsWith({}));
      final cubit = ConnectionModeCubit(store: store);
      await cubit.setMode(WindowsConnectionMode.systemProxy);
      expect(cubit.state, WindowsConnectionMode.systemProxy);
      expect(store.load(), WindowsConnectionMode.systemProxy);
    });

    test('a call that changes nothing emits nothing', () async {
      final cubit = ConnectionModeCubit(
        store: ConnectionModeStore(await prefsWith({})),
      );
      final emitted = <WindowsConnectionMode>[];
      final sub = cubit.stream.listen(emitted.add);
      await cubit.setMode(WindowsConnectionMode.tun);
      await Future<void>.delayed(Duration.zero);
      expect(emitted, isEmpty);
      await sub.cancel();
    });
  });

  group('CubitLaunchSettings', () {
    test('reads the cubits at the moment of the start', () async {
      final prefs = await prefsWith({});
      final mode = ConnectionModeCubit(store: ConnectionModeStore(prefs));
      final lan = LanBypassCubit(store: LanBypassStore(prefs));
      final settings = CubitLaunchSettings(mode, lan);

      expect(settings.mode, WindowsConnectionMode.tun);
      expect(settings.lanBypass, isTrue);

      await mode.setMode(WindowsConnectionMode.systemProxy);
      await lan.setEnabled(enabled: false);

      expect(settings.mode, WindowsConnectionMode.systemProxy);
      expect(settings.lanBypass, isFalse);
    });
  });
}
