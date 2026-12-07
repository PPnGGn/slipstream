import 'dart:io';

import 'package:slipstream/core/platform/windows/advapi32.dart';
import 'package:slipstream/core/platform/windows/wininet.dart';
import 'package:slipstream/features/vpn/data/windows/restore_proxy_command.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';
import 'package:slipstream/features/vpn/data/windows/windows_system_proxy.dart';

/// "Internet Settings" of the current user in the registry: where the proxy
/// of Windows lives (Settings → Network → Proxy writes the same values).
class RegistryInternetSettings implements InternetSettings {
  /// [keyPath] is only different in the tests.
  RegistryInternetSettings({
    this.keyPath = r'Software\Microsoft\Windows\CurrentVersion\Internet Settings',
  });

  final String keyPath;

  @override
  Map<String, Object> read(List<String> names) {
    final key = RegistryKey.open(RegistryKey.hkcu, keyPath);
    if (key == null) return {};
    try {
      return {
        for (final name in names)
          if (key.read(name) case final Object value) name: value,
      };
    } finally {
      key.close();
    }
  }

  @override
  void write(Map<String, Object?> changes) {
    final key = RegistryKey.create(RegistryKey.hkcu, keyPath);
    try {
      changes.forEach((name, value) {
        switch (value) {
          case null:
            key.delete(name);
          case int():
            key.setDword(name, value);
          case String():
            key.setString(name, value);
          default:
            throw ArgumentError('$name: only int and String are stored');
        }
      });
    } finally {
      key.close();
    }
  }

  @override
  void notifyChanged() => notifyInternetSettingsChanged();
}

/// [LogonRestore] by the user's `RunOnce` key: Windows runs the command once at
/// the next logon, without administrator rights, and removes the entry.
class RunOnceLogonRestore implements LogonRestore {
  /// [keyPath] is only different in the tests.
  RunOnceLogonRestore(
    this._exe, {
    this.keyPath = r'Software\Microsoft\Windows\CurrentVersion\RunOnce',
  });

  static const _name = 'SlipstreamRestoreProxy';

  final String _exe;
  final String keyPath;

  @override
  void arm() {
    final key = RegistryKey.create(RegistryKey.hkcu, keyPath);
    try {
      key.setString(_name, restoreProxyCommandLine(_exe));
    } finally {
      key.close();
    }
  }

  @override
  void disarm() {
    final key = RegistryKey.open(RegistryKey.hkcu, keyPath, write: true);
    if (key == null) return;
    try {
      key.delete(_name);
    } finally {
      key.close();
    }
  }
}

/// The backup of the proxy settings as a file (it must outlive the app: a
/// killed app is exactly when it is needed).
class FileProxyBackupStore implements ProxyBackupStore {
  FileProxyBackupStore(this._file);

  final File _file;

  @override
  String? read() => _file.existsSync() ? _file.readAsStringSync() : null;

  @override
  void write(String text) {
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(text, flush: true);
  }

  @override
  void clear() {
    if (_file.existsSync()) _file.deleteSync();
  }
}
