import 'package:flutter/foundation.dart';

/// The Security & tunnel page: the IPv6 switch and the kill switch work through
/// the Android VPN service and through the Windows service's tunnel (its
/// firewall rules). iOS keeps its own tunnel setup.
bool isSecuritySupported(TargetPlatform platform) =>
    platform == TargetPlatform.android || platform == TargetPlatform.windows;
