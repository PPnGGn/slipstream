import 'package:injectable/injectable.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';

/// How a Windows session carries the traffic. The tunnel by default: it takes
/// everything, with no setup in the programs. The stored text is the `wire`
/// name of the mode, so never rename it.
@lazySingleton
class ConnectionModeStore {
  static const _key = 'windows_connection_mode';

  final SharedPreferences _prefs;

  ConnectionModeStore(this._prefs);

  WindowsConnectionMode load() {
    final stored = _prefs.getString(_key);
    for (final mode in WindowsConnectionMode.values) {
      if (mode.wire == stored) return mode;
    }
    return WindowsConnectionMode.tun;
  }

  Future<void> save(WindowsConnectionMode mode) =>
      _prefs.setString(_key, mode.wire);
}
