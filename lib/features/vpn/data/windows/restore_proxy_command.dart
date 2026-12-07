import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:slipstream/features/vpn/data/windows/registry_internet_settings.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';
import 'package:slipstream/features/vpn/data/windows/win32_pipe.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';
import 'package:slipstream/features/vpn/data/windows/windows_system_proxy.dart';

/// `slipstream.exe --restore-proxy`: puts the Windows proxy back and ends, with
/// no window. Run by Windows at the logon after a reboot ([LogonRestore]) and by
/// the uninstaller.
const restoreProxyFlag = '--restore-proxy';

String restoreProxyCommandLine(String exe) => '"$exe" $restoreProxyFlag';

/// Whether the service runs a session of the System Proxy mode, which still
/// needs the proxy. A service that does not answer has none.
Future<bool> systemProxySessionAlive(ServiceApi service) async {
  try {
    final result = await service.call(
      'status',
      timeout: const Duration(seconds: 5),
    );
    final state = result['state'];
    return result['mode'] == WindowsConnectionMode.systemProxy.wire &&
        (state == 'connected' || state == 'connecting');
  } on Object {
    return false;
  }
}

/// Puts the proxy back unless a session still uses it. That happens after a
/// logoff, which the service outlives; Windows has dropped the entry by then,
/// so it is asked for again.
Future<void> restoreLeftoverProxy({
  required ServiceApi service,
  required SystemProxy proxy,
  required LogonRestore logon,
}) async {
  if (await systemProxySessionAlive(service)) {
    logon.arm();
    return;
  }
  await proxy.restore();
}

/// Where the settings the user had are kept: next to the other files of the app.
Future<File> proxyBackupFile() async {
  final dir = await getApplicationSupportDirectory();
  return File('${dir.path}${Platform.pathSeparator}proxy_backup.json');
}

/// [restoreLeftoverProxy] with the real parts, built by hand: the command must
/// not start the rest of the app.
Future<void> runRestoreProxyCommand() async {
  final logon = RunOnceLogonRestore(Platform.resolvedExecutable);
  await restoreLeftoverProxy(
    service: ServiceClient(Win32PipeConnector()),
    proxy: WindowsSystemProxy(
      RegistryInternetSettings(),
      FileProxyBackupStore(await proxyBackupFile()),
      logon: logon,
    ),
    logon: logon,
  );
}
