import 'package:flutter/foundation.dart';

/// Only Windows has a choice of how the traffic is carried (the tunnel or the
/// system proxy). Android and iOS have the one VPN the system gives them.
bool isConnectionModeSupported(TargetPlatform platform) =>
    platform == TargetPlatform.windows;
