import 'package:flutter/foundation.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';
import 'package:slipstream/l10n/gen/app_localizations.dart';

String connectionModeLabel(AppLocalizations l10n, WindowsConnectionMode mode) =>
    switch (mode) {
      WindowsConnectionMode.tun => l10n.connectionModeTun,
      WindowsConnectionMode.systemProxy => l10n.connectionModeProxy,
    };

String connectionModeHint(AppLocalizations l10n, WindowsConnectionMode mode) =>
    switch (mode) {
      WindowsConnectionMode.tun => l10n.connectionModeTunHint,
      WindowsConnectionMode.systemProxy => l10n.connectionModeProxyHint,
    };

/// Whether the kill switch and the IPv6 switch do anything. They are switches
/// of the tunnel: on Android the VPN service is one, on Windows only the
/// tunnel mode is ([mode] is the connection mode; null where there is none).
bool tunnelSwitchesApply(
  TargetPlatform platform,
  WindowsConnectionMode? mode,
) => platform != TargetPlatform.windows || mode == WindowsConnectionMode.tun;
