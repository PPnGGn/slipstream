import 'dart:io';

import 'package:injectable/injectable.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';

/// Hands the geo files of the app to the service, which keeps a copy of its own
/// (it never reads a path from the app, only the folder the app names, opened
/// as the user who asked: docs/windows.md, "import_geo"). Skipped when the files
/// are the ones it already has.
@lazySingleton
class WindowsGeoImporter {
  WindowsGeoImporter(this._service);

  final ServiceApi _service;

  /// What the files looked like when they were last handed over.
  String? _imported;

  /// Returns whether the service has the files of [dir] now. A refusal of the
  /// service (`geo_failed`) is not an error here: the config is built for the
  /// files the app has, and the service falls back to what it holds. A service
  /// that cannot be reached is the caller's to find out.
  Future<bool> offer(String? dir, {void Function(String)? onRefused}) async {
    if (dir == null || dir.isEmpty) return false;
    final signature = _signature(dir);
    if (signature == null) return false;
    if (signature == _imported) return true;
    try {
      await _service.call('import_geo', params: {'dir': dir});
      _imported = signature;
      return true;
    } on ServiceException catch (e) {
      onRefused?.call(e.message);
      return false;
    }
  }

  String? _signature(String dir) {
    final parts = <String>[dir];
    for (final name in const ['geosite.dat', 'geoip.dat']) {
      final file = File('$dir${Platform.pathSeparator}$name');
      if (!file.existsSync()) return null;
      final stat = file.statSync();
      parts.add('${stat.size}@${stat.modified.millisecondsSinceEpoch}');
    }
    return parts.join('|');
  }
}
