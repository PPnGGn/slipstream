import 'dart:io';

import 'package:flutter/services.dart' show BinaryMessenger;
import 'package:slipstream/core/platform/windows/advapi32.dart';
import 'package:slipstream/features/client_identity/data/device_info_api.g.dart';

/// "10.0.26300" out of `Platform.operatingSystemVersion`, which on Windows reads
/// `"Windows 10 Pro" 10.0 (Build 26300)`. A text that has no such numbers is
/// returned as it is.
String windowsVersionOf(String text) {
  final version = RegExp(r'(\d+\.\d+)').firstMatch(text)?.group(1);
  final build = RegExp(r'Build (\d+)').firstMatch(text)?.group(1);
  if (version == null) return text;
  return build == null ? version : '$version.$build';
}

/// What the panel is told about this PC (see docs/client-identity.md). The
/// device id is the `MachineGuid` of the installation, which the HWID is made
/// from like on the phone: hashed with the app's salt, never sent as it is.
///
/// Implements the Pigeon class so that `ClientIdentityRepository` does not
/// know the difference; the model is "PC" (the real model needs WMI, and a
/// hostname would be a thing to leak).
class WindowsDeviceInfo implements DeviceInfoApi {
  WindowsDeviceInfo({String? Function()? machineGuid, String Function()? osVersion})
    : _machineGuid = machineGuid ?? readMachineGuid,
      _osVersion = osVersion ?? (() => Platform.operatingSystemVersion);

  final String? Function() _machineGuid;
  final String Function() _osVersion;

  @override
  // ignore: non_constant_identifier_names
  BinaryMessenger? get pigeonVar_binaryMessenger => null;

  @override
  // ignore: non_constant_identifier_names
  String get pigeonVar_messageChannelSuffix => '';

  @override
  Future<DeviceInfoMessage> getDeviceInfo() async {
    String? guid;
    try {
      guid = _machineGuid();
    } on Object {
      guid = null; // headers are best effort: no id, a random HWID instead
    }
    return DeviceInfoMessage(
      deviceId: guid,
      os: 'Windows',
      osVersion: windowsVersionOf(_osVersion()),
      model: 'PC',
    );
  }
}
