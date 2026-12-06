import 'dart:async';
import 'dart:io';

import 'package:injectable/injectable.dart';
import 'package:slipstream/features/language/data/current_l10n.dart';
import 'package:slipstream/features/vpn/data/vpn_api.g.dart';
import 'package:slipstream/features/vpn/data/vpn_event_receiver.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';
import 'package:slipstream/features/vpn/data/windows/windows_geo_importer.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';
import 'package:slipstream/features/vpn/data/windows/windows_vpn_connection.dart';

@module
abstract class VpnModule {
  /// The Pigeon bridge to the native VPN service on Android and iOS; on
  /// Windows the service reached through its named pipe, which answers the same
  /// calls and feeds the same event receiver.
  @lazySingleton
  VpnConnection vpnConnection(
    NativeVpnEventReceiver events,
    ServiceApi service,
    WindowsLaunchSettings settings,
    SystemProxy systemProxy,
    CurrentL10n l10n,
    WindowsGeoImporter geoImporter,
  ) {
    if (!Platform.isWindows) return VpnConnection();
    final connection = WindowsVpnConnection(
      service: service,
      events: events,
      settings: settings,
      systemProxy: systemProxy,
      l10n: () => l10n.value,
      geoImporter: geoImporter,
    );
    connection.listen();
    // A proxy the last run left behind (the app was killed in System Proxy
    // mode) must not keep pointing at a port nobody listens on.
    unawaited(connection.recoverProxy());
    return connection;
  }

  @lazySingleton
  NativeVpnEventReceiver get vpnEventReceiver =>
      NativeVpnEventReceiver()..register();
}
