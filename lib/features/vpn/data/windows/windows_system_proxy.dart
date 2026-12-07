import 'dart:convert';

import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';

/// The values of "Internet Settings" that make up the proxy of Windows. The
/// names are the registry's.
const _proxyEnable = 'ProxyEnable'; // DWORD: 1 = the proxy is on
const _proxyServer = 'ProxyServer'; // text: host:port
const _proxyOverride = 'ProxyOverride'; // text: what skips the proxy
const _autoConfigUrl = 'AutoConfigURL'; // text: address of a setup script

const _names = [_proxyEnable, _proxyServer, _proxyOverride, _autoConfigUrl];

/// The Internet Settings of the current user (the registry, in the real app).
/// Only the proxy values are ever asked for.
abstract interface class InternetSettings {
  /// The values among [names] that are set; the others are absent. A value is
  /// an `int` (DWORD) or a `String`.
  Map<String, Object> read(List<String> names);

  /// Sets the values; a `null` deletes the value.
  void write(Map<String, Object?> changes);

  /// Tells the system and the programs running that the settings changed
  /// (`InternetSetOption`), so they do not wait for a restart.
  void notifyChanged();
}

/// Where the settings the user had are kept while the app has changed them:
/// outside the registry key it changes, and on disk, so that they survive the
/// app being killed.
abstract interface class ProxyBackupStore {
  String? read();

  void write(String text);

  void clear();
}

/// What a private network is, for the "bypass LAN" switch: the ranges that
/// never leave the local network, and the names the system uses for them.
final _lanOverride = [
  '10.*',
  for (var i = 16; i <= 31; i++) '172.$i.*',
  '192.168.*',
  '169.254.*',
  '<local>',
];

/// Always skips the proxy: this PC itself. A program talking to its own
/// services must never travel through the VPN.
const _loopbackOverride = ['localhost', '127.*', '[::1]'];

/// [SystemProxy] by the Windows proxy settings of the user (HKCU; the
/// service's HKCU is another one, which is why the app does this and not the
/// service).
///
/// The settings the user had are written to [_backup] before anything is
/// changed, and put back by [restore] (when the session ends, when the service
/// is lost, and at the start of the app after a crash). A setting the user
/// changed themselves in the meantime is left as they set it. For as long as
/// the proxy is ours, [LogonRestore] covers the reboot nobody follows with a
/// start of the app.
class WindowsSystemProxy implements SystemProxy {
  WindowsSystemProxy(this._settings, this._backup, {LogonRestore? logon})
    : _logon = logon;

  final InternetSettings _settings;
  final ProxyBackupStore _backup;
  final LogonRestore? _logon;

  @override
  Future<void> apply(String address, {required bool bypassLan}) async {
    // A backup that is still there is from a run that never put the settings
    // back: it holds what the user had, the current values are our leftovers.
    final existing = _readBackup();
    final previous = existing?.previous ?? _settings.read(_names);

    final ours = <String, Object?>{
      _proxyEnable: 1,
      _proxyServer: address,
      _proxyOverride: [
        ..._loopbackOverride,
        if (bypassLan) ..._lanOverride,
      ].join(';'),
      // A setup script would be asked first and could send the traffic
      // elsewhere.
      _autoConfigUrl: null,
    };

    _backup.write(_encode(previous: previous, ours: address));
    // Before the change: a PC that goes down in between has the entry already.
    _armLogonRestore();
    try {
      _settings.write(ours);
    } on Object {
      if (existing == null) _forget();
      rethrow;
    }
    _settings.notifyChanged();
  }

  @override
  Future<void> restore() async {
    final record = _readBackup();
    if (record == null) {
      _forget(); // unreadable or absent: either way there is nothing
      return;
    }

    final current = _settings.read(_names);
    final stillOurs =
        current[_proxyEnable] == 1 && current[_proxyServer] == record.ours;
    if (stillOurs) {
      _settings.write({
        for (final name in _names) name: record.previous[name],
      });
      _settings.notifyChanged();
    }
    _forget();
  }

  /// Drops what was kept for a restore: there is nothing left to put back.
  void _forget() {
    _backup.clear();
    try {
      _logon?.disarm();
    } on Object {
      // An entry left behind finds no backup and changes nothing.
    }
  }

  void _armLogonRestore() {
    try {
      _logon?.arm();
    } on Object {
      // A safety net only: the next start of the app restores as well.
    }
  }

  _Record? _readBackup() {
    final text = _backup.read();
    if (text == null) return null;
    try {
      final json = jsonDecode(text) as Map<String, Object?>;
      final previous = <String, Object>{};
      for (final entry in (json['previous'] as Map<String, Object?>).entries) {
        final value = entry.value;
        if (_names.contains(entry.key) && (value is int || value is String)) {
          previous[entry.key] = value!;
        }
      }
      return _Record(previous, json['ours'] as String);
    } on Object {
      return null;
    }
  }

  String _encode({required Map<String, Object> previous, required String ours}) =>
      jsonEncode({'previous': previous, 'ours': ours});
}

class _Record {
  const _Record(this.previous, this.ours);

  final Map<String, Object> previous;
  final String ours;
}
