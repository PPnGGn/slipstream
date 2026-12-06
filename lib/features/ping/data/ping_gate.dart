import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/connection_mode/cubit/connection_mode_cubit.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';

/// Whether a ping of the servers means anything right now.
abstract interface class PingGate {
  bool get allowed;
}

/// A ping is the time of a TCP handshake with the server. On Windows the app is
/// not outside its own tunnel (Android's VPN service leaves the app out, so its
/// sockets go straight to the network), so while the tunnel is up the handshake
/// is finished by the tunnel's own TCP stack, at once, and every server answers
/// in about 0 ms. The numbers would be false: no run is made then, and the
/// earlier numbers stay on the screen. The system proxy does not catch sockets
/// that do not use it, so there pings are true.
///
/// A tunnel that is coming up counts as up (its routes arrive before the state
/// says "connected"), and so does the kill switch's hold.
bool shouldPingServers({
  required TargetPlatform platform,
  required VpnState vpn,
  required WindowsConnectionMode windowsMode,
}) {
  if (platform != TargetPlatform.windows) return true;
  if (windowsMode != WindowsConnectionMode.tun) return true;
  return vpn.maybeWhen(
    connecting: () => false,
    connected: (_, _, _, _) => false,
    blocked: (_) => false,
    orElse: () => true,
  );
}

@LazySingleton(as: PingGate)
class VpnPingGate implements PingGate {
  VpnPingGate(this._vpn, this._mode);

  final VpnServiceCubit _vpn;
  final ConnectionModeCubit _mode;

  @override
  bool get allowed => shouldPingServers(
    platform: defaultTargetPlatform,
    vpn: _vpn.state,
    windowsMode: _mode.state,
  );
}
