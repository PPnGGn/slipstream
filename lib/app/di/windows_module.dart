import 'dart:io';

import 'package:injectable/injectable.dart';
import 'package:slipstream/features/vpn/data/windows/registry_internet_settings.dart';
import 'package:slipstream/features/vpn/data/windows/restore_proxy_command.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';
import 'package:slipstream/features/vpn/data/windows/win32_pipe.dart';
import 'package:slipstream/features/vpn/data/windows/windows_system_proxy.dart';

/// The parts of the Windows connection. They are built on every platform (they
/// are light and touch no Windows API until used) and only the Windows build
/// of `VpnModule` makes use of them.
@module
abstract class WindowsModule {
  @lazySingleton
  ServiceApi get serviceApi => ServiceClient(Win32PipeConnector());

  @lazySingleton
  InternetSettings get internetSettings => RegistryInternetSettings();

  /// Next to the other files of the app, so that it outlives a crash and is
  /// found again by the next start.
  @preResolve
  @singleton
  Future<ProxyBackupStore> get proxyBackupStore async =>
      FileProxyBackupStore(await proxyBackupFile());

  @lazySingleton
  SystemProxy systemProxy(InternetSettings settings, ProxyBackupStore backup) =>
      WindowsSystemProxy(
        settings,
        backup,
        logon: RunOnceLogonRestore(Platform.resolvedExecutable),
      );
}
