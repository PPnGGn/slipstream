import 'dart:io';

import 'package:injectable/injectable.dart';
import 'package:slipstream/features/client_identity/data/device_info_api.g.dart';
import 'package:slipstream/features/client_identity/data/windows_device_info.dart';

@module
abstract class DeviceModule {
  /// The Pigeon bridge on the phones; on Windows the registry answers.
  @lazySingleton
  DeviceInfoApi get deviceInfoApi =>
      Platform.isWindows ? WindowsDeviceInfo() : DeviceInfoApi();
}
